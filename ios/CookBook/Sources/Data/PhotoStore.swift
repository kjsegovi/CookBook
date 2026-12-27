import CryptoKit
import UIKit

enum PhotoVariant: String, Sendable, CaseIterable { case thumbnail, full }

/// Recipe photos, kept on the phone so they show without a connection.
actor PhotoStore {
    private let server: CookbookServer, transport: any Transport, folder: URL
    private let memory = NSCache<NSString, UIImage>()
    private var downloads: [String: Task<Data, any Error>] = [:]
    private var queue: [PhotoVariant: [String: [CheckedContinuation<CookbookServer.PhotoLink, any Error>]]] = [:]
    private var flushScheduled = false
    private var generation = 0

    init(server: CookbookServer, transport: any Transport, folder: URL = .applicationSupportDirectory.appending(path: "Photos", directoryHint: .isDirectory)) {
        (self.server, self.transport, self.folder) = (server, transport, folder)
        memory.totalCostLimit = 80_000_000
    }

    /// The photo, or nil when it can't be had right now. Full photos fall back to their saved preview.
    func image(_ reference: String, _ variant: PhotoVariant) async -> UIImage? {
        let key = Self.name(reference, variant)
        if let image = memory.object(forKey: key as NSString) { return image }
        if let data = try? await data(reference, variant), let image = Self.decode(data, maximum: variant == .full ? 1600 : 480) {
            memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4)
            return image
        }
        return variant == .full && !Task.isCancelled ? await image(reference, .thumbnail) : nil
    }
    /// Saves previews ahead of time, a few at once, so the library looks right offline.
    func savePreviews(_ references: [String]) async {
        let missing = references.filter { !FileManager.default.fileExists(atPath: file(Self.name($0, .thumbnail)).path) }
        await withTaskGroup(of: Void.self) { group in
            for (index, reference) in missing.enumerated() {
                if index >= 6 { await group.next() }
                group.addTask { _ = try? await self.data(reference, .thumbnail) }
            }
        }
    }
    func removeAll() {
        generation += 1
        downloads.values.forEach { $0.cancel() }
        downloads = [:]
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    private func data(_ reference: String, _ variant: PhotoVariant) async throws -> Data {
        let name = Self.name(reference, variant)
        if let saved = try? Data(contentsOf: file(name)) { return saved }
        if let running = downloads[name] { return try await running.value }
        let started = generation
        let task = Task { try await download(reference, variant) }
        downloads[name] = task
        defer { if generation == started { downloads[name] = nil } }
        let data = try await task.value
        // Never write one account's photo after it signed out.
        guard generation == started else { throw CancellationError() }
        try? CookbookFiles.prepare(folder)
        try? data.write(to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return data
    }
    private func download(_ reference: String, _ variant: PhotoVariant) async throws -> Data {
        guard reference.hasPrefix("photo:") else {
            // Some recipes point at a picture on another website.
            guard let url = URL(string: reference), url.scheme == "https" else { throw ServerError.unreadable }
            return try await fetch(url)
        }
        let link = try await link(reference, variant)
        do { return try await fetch(link.url) }
        catch ServerError.server { if let fallback = link.fallback { return try await fetch(fallback) } else { throw ServerError.unreadable } }
    }
    private func fetch(_ url: URL) async throws -> Data {
        let (data, status) = try await transport.send(URLRequest(url: url))
        guard status == 200 else { throw ServerError.server(status) }
        guard data.count <= 12_000_000, UIImage(data: data) != nil else { throw ServerError.unreadable }
        return data
    }

    /// Gathers the photos asked for at about the same time into one request.
    private func link(_ reference: String, _ variant: PhotoVariant) async throws -> CookbookServer.PhotoLink {
        try await withCheckedThrowingContinuation { waiter in
            queue[variant, default: [:]][reference, default: []].append(waiter)
            guard !flushScheduled else { return }
            flushScheduled = true
            Task { try? await Task.sleep(for: .milliseconds(20)); flush() }
        }
    }
    private func flush() {
        flushScheduled = false
        let queued = queue
        queue = [:]
        for (variant, waiters) in queued {
            let references = waiters.keys.sorted()
            for start in stride(from: 0, to: references.count, by: 24) {
                let batch = Array(references[start..<min(start + 24, references.count)])
                Task {
                    let answer: Result<[String: CookbookServer.PhotoLink], any Error>
                    do { answer = .success(try await server.photoLinks(batch, variant)) } catch { answer = .failure(error) }
                    for reference in batch {
                        let result = answer.flatMap { links in links[reference].map { .success($0) } ?? .failure(ServerError.unreadable) }
                        waiters[reference]?.forEach { $0.resume(with: result) }
                    }
                }
            }
        }
    }

    private func file(_ name: String) -> URL { folder.appending(path: name) }
    private static func name(_ reference: String, _ variant: PhotoVariant) -> String {
        SHA256.hash(data: Data(reference.utf8)).map { String(format: "%02x", $0) }.joined() + "-" + variant.rawValue
    }
    private static func decode(_ data: Data, maximum: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maximum] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
