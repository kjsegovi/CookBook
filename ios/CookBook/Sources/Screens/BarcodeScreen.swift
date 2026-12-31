import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Reads a food package's barcode with the camera, or takes the number typed in.
struct BarcodeScreen: View {
    /// Called with the food, or nil when neither database knows the package.
    let found: (Food?) -> Void
    let cancel: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var canScan = false
    @State private var typed = ""
    @State private var problem: String?
    @State private var looking: Task<Void, Never>?
    @State private var isUnknown = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if canScan {
                    BarcodeCamera { payload, isShort in if looking == nil, !isUnknown { look(up: Barcode.number(payload, isShort: isShort)) } }
                        .overlay(alignment: .bottom) { if looking != nil { ProgressView("Looking it up…").padding().background(.regularMaterial, in: .capsule).padding() } }
                        .clipShape(.rect(cornerRadius: 20))
                        .accessibilityLabel("Camera. Point it at the barcode.")
                } else {
                    ContentUnavailableView("The camera isn’t available", systemImage: "barcode.viewfinder", description: Text("Allow it for HealthyTracking in Settings, or type the number under the barcode."))
                }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                HStack {
                    TextField("Number under the barcode", text: $typed).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Button("Look up") { look(up: Barcode.number(typed)) }.buttonStyle(.borderedProminent).tint(.action).disabled(typed.isEmpty || looking != nil)
                }
            }
            .padding(20)
            .background(.paper)
            .navigationTitle("Scan a barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: cancel) } }
            .alert("This package isn’t listed yet", isPresented: $isUnknown) {
                Button("Add it yourself") { found(nil) }
                Button("Scan another", role: .cancel) {}
            } message: { Text("You can type in the numbers from its label.") }
        }
        .task {
            guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video) else { return }
            canScan = DataScannerViewController.isAvailable
        }
        .onDisappear { looking?.cancel() }
    }

    private func look(up number: String?) {
        guard let number else { problem = "That isn’t a food package’s barcode."; return }
        problem = nil
        looking = Task {
            let answer: Result<Food?, any Error>
            do { answer = .success(try await kitchen.server.food(barcode: number)) } catch { answer = .failure(error) }
            guard !Task.isCancelled else { return }
            looking = nil
            switch answer {
            case .success(.some(let food)): found(food)
            case .success(.none): isUnknown = true
            case .failure(let error): problem = (error as? ServerError)?.message ?? ServerError.offline.message
            }
        }
    }
}

private struct BarcodeCamera: UIViewControllerRepresentable {
    let read: (_ payload: String, _ isShort: Bool) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .itf14])], qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) { context.coordinator.read = read }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }
    func makeCoordinator() -> Coordinator { Coordinator(read: read) }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var read: (String, Bool) -> Void
        init(read: @escaping (String, Bool) -> Void) { self.read = read }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                guard let payload = code.payloadStringValue else { continue }
                return read(payload, code.observation.symbology == .upce)
            }
        }
    }
}
