import Foundation

/// Reads and writes the log's dates, which carry fractions of a second.
enum LogCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.text(date))
        }
        return encoder
    }
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer(), text = try container.decode(String.self)
            guard let date = Self.date(text) else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a time: \(text)") }
            return date
        }
        return decoder
    }
    static func text(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    /// The database writes up to six decimals and "+00:00", so both are taken apart by hand.
    static func date(_ text: String) -> Date? {
        let text = text.hasSuffix("+00:00") ? text.dropLast(6) + "Z" : Substring(text)
        guard let dot = text.firstIndex(of: ".") else { return try? Date(String(text), strategy: .iso8601) }
        let rest = text[text.index(after: dot)...], digits = rest.prefix(while: \.isNumber)
        guard let whole = try? Date(String(text[..<dot] + rest.dropFirst(digits.count)), strategy: .iso8601), let fraction = Double("0.\(digits)") else { return nil }
        return whole.addingTimeInterval(fraction)
    }
}

/// One change on its way to the server: a new or edited entry, or a removal.
struct LogChange: Encodable, Equatable, Sendable {
    let id: UUID, changedAt: Date
    private let entry: LogEntry?, removal: SavedLog.Removal?
    init(_ entry: LogEntry) { (id, changedAt, self.entry, removal) = (entry.id, entry.changedAt, entry, nil) }
    init(_ removal: SavedLog.Removal) { (id, changedAt, entry, self.removal) = (removal.id, removal.changedAt, nil, removal) }
    var isRemoval: Bool { removal != nil }
    func encode(to encoder: Encoder) throws {
        if let entry { try entry.encode(to: encoder) } else { try removal?.encode(to: encoder) }
    }
}

/// What `sync_health_log` answers.
struct LogReply: Decodable, Sendable {
    struct Goal: Codable, Equatable, Sendable { var changedAt: Date, values: Goals }
    enum Row: Decodable, Sendable {
        case entry(LogEntry), removed(UUID)
        /// Something a newer version of the app saved. Left alone.
        case unknown
        private enum Keys: CodingKey { case id, deleted }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            if try c.decodeIfPresent(Bool.self, forKey: .deleted) == true { self = .removed(try c.decode(UUID.self, forKey: .id)) }
            else if let entry = try? LogEntry(from: decoder) { self = .entry(entry) }
            else { self = .unknown }
        }
    }
    var revision: Int, more: Bool, entries: [Row], goals: Goal?
}

/// One person's log as kept on this phone, with the changes the server hasn't confirmed yet.
struct SavedLog: Codable, Equatable, Sendable {
    struct Removal: Codable, Equatable, Sendable {
        var id: UUID, kind: LogEntry.Kind, day: Day, changedAt: Date, deleted = true
    }
    private(set) var entries: [LogEntry] = []
    private(set) var goals = LogReply.Goal(changedAt: Date(timeIntervalSince1970: 0), values: Goals())
    private(set) var revision = 0
    private var unsent: Set<UUID> = [], removals: [Removal] = [], goalsUnsent = false
    /// Set once everything the server holds has been read. Optional, because older copies don't have it.
    private var hasReadAll: Bool?

    /// True when an entry missing here was really removed, and isn't just still on its way.
    var isComplete: Bool { hasReadAll == true }
    var changes: [LogChange] { removals.map(LogChange.init) + entries.filter { unsent.contains($0.id) }.map(LogChange.init) }
    var unsentGoals: LogReply.Goal? { goalsUnsent ? goals : nil }
    var unsentCount: Int { unsent.count + removals.count + (goalsUnsent ? 1 : 0) }

    mutating func save(_ entry: LogEntry, at now: Date = .now) {
        var entry = entry
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entry.changedAt = Self.later(now, than: entries[index].changedAt)
            entries[index] = entry
        } else {
            entry.changedAt = now
            entries.append(entry)
        }
        unsent.insert(entry.id)
    }
    mutating func remove(_ id: UUID, at now: Date = .now) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: index)
        unsent.remove(id)
        removals.append(Removal(id: id, kind: entry.details.kind, day: entry.day, changedAt: Self.later(now, than: entry.changedAt)))
    }
    mutating func save(_ new: Goals, at now: Date = .now) {
        goals = LogReply.Goal(changedAt: Self.later(now, than: goals.changedAt), values: new)
        goalsUnsent = true
    }
    /// A phone with a slow clock must still be able to change what another device saved.
    private static func later(_ now: Date, than old: Date) -> Date { max(now, old.addingTimeInterval(0.001)) }

    /// Takes in an answer. Changes made while it was on its way stay queued and win here until they are sent.
    mutating func apply(_ reply: LogReply, sent: [LogChange], goals sentGoals: LogReply.Goal?) {
        for change in sent {
            if change.isRemoval { removals.removeAll { $0.id == change.id } }
            else if entries.contains(where: { $0.id == change.id && $0.changedAt == change.changedAt }) { unsent.remove(change.id) }
        }
        if let sentGoals, sentGoals == goals { goalsUnsent = false }
        let waiting = unsent.union(removals.map(\.id))
        var byID = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }), gone: Set<UUID> = []
        for row in reply.entries {
            switch row {
            case .entry(let entry) where !waiting.contains(entry.id):
                if let index = byID[entry.id] { entries[index] = entry } else { byID[entry.id] = entries.count; entries.append(entry) }
            case .removed(let id) where !waiting.contains(id): gone.insert(id)
            default: break
            }
        }
        if !gone.isEmpty { entries.removeAll { gone.contains($0.id) } }
        if let goals = reply.goals, !goalsUnsent { self.goals = goals }
        revision = reply.revision
        if !reply.more { hasReadAll = true }
    }
    /// Stops sending something the server will never accept. An entry stays on this phone.
    mutating func giveUp(on id: UUID?) {
        guard let id else { goalsUnsent = false; return }
        unsent.remove(id)
        removals.removeAll { $0.id == id }
    }
}

/// Keeps each account's log in its own file. Signing out removes it.
struct LogFiles: Sendable {
    let folder: URL
    init(folder: URL = .applicationSupportDirectory.appending(path: "HealthLog", directoryHint: .isDirectory)) { self.folder = folder }

    private func file(_ userID: String) -> URL { folder.appending(path: "log-\(userID.filter { $0.isLetter || $0.isNumber || $0 == "-" }).json") }
    func load(_ userID: String) -> SavedLog? {
        let file = file(userID)
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let log = try? LogCoding.decoder().decode(SavedLog.self, from: data) { return log }
        // It may hold entries that were never sent, so a copy that can't be read is set aside, not replaced.
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970))"))
        return nil
    }
    func save(_ log: SavedLog, _ userID: String) throws {
        try CookbookFiles.prepare(folder)
        try LogCoding.encoder().encode(log).write(to: file(userID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func remove(_ userID: String) { try? FileManager.default.removeItem(at: file(userID)) }
}
