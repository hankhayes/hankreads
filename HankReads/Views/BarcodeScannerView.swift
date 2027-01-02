import SwiftUI
import AVFoundation
import VisionKit

/// The camera, looking for a book's barcode. Shown as a sheet from the button
/// in Add a Book's search field; hands back an ISBN and nothing else — looking
/// it up is search's job.
///
/// VisionKit's `DataScannerViewController` does the work, including the
/// "move closer" guidance and pinch to zoom.
struct BarcodeScannerView: View {
    /// Called once, with a valid ISBN-13. The caller dismisses.
    var onScan: (String) -> Void

    /// False in the simulator, where the button that opens this is hidden.
    static var isSupported: Bool { DataScannerViewController.isSupported }

    private enum Access { case asking, granted, denied }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var access: Access = .asking
    /// A barcode was read but it isn't a book's — said out loud, because a
    /// camera that ignores the barcode in front of it looks broken.
    @State private var sawOtherBarcode = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Scan a Barcode")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        // Asked for here rather than left to the scanner, which reports itself
        // unavailable until the answer is yes.
        .task {
            access = await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        }
    }

    @ViewBuilder
    private var content: some View {
        if access == .denied {
            ContentUnavailableView {
                Label("No camera access", systemImage: "camera")
            } description: {
                Text("Turn on Camera for HankReads in Settings to scan barcodes.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        } else if failed {
            ContentUnavailableView(
                "Camera unavailable",
                systemImage: "camera",
                description: Text("The camera couldn't start. Close this and try again.")
            )
        } else if access == .granted {
            BarcodeCamera(
                isActive: scenePhase == .active,
                onBarcode: { payload in
                    guard let isbn = ISBN.fromBarcode(payload) else {
                        sawOtherBarcode = true
                        return false
                    }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onScan(isbn)
                    return true
                },
                onFailure: { failed = true }
            )
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                Text(sawOtherBarcode
                     ? "That isn\u{2019}t an ISBN. Look for a barcode starting 978 or 979; on older paperbacks it can be inside the front cover."
                     : "Point the camera at the barcode on the back cover.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                    .padding()
            }
        } else {
            Color.clear
        }
    }
}

private struct BarcodeCamera: UIViewControllerRepresentable {
    /// Re-evaluated on returning from the background, so a scanner the system
    /// stopped gets started again.
    let isActive: Bool
    /// Returns true once it has what it wants, after which nothing more is sent.
    let onBarcode: (String) -> Bool
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            // EAN-13 only: that's what an ISBN is printed as, and it keeps the
            // little five-digit price barcode beside it out of the running.
            recognizedDataTypes: [.barcode(symbologies: [.ean13])],
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
        guard isActive, !context.coordinator.isDone, !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            // Deferred: this is the middle of a view update.
            let onFailure = onFailure
            Task { @MainActor in onFailure() }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: BarcodeCamera
        /// The camera keeps reporting while the sheet slides away; one scan must
        /// be one lookup.
        private(set) var isDone = false

        init(_ parent: BarcodeCamera) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(addedItems, from: dataScanner)
        }

        // Updates too: a barcode can be misread at first and corrected in place.
        func dataScanner(_ dataScanner: DataScannerViewController,
                         didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(updatedItems, from: dataScanner)
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.onFailure()
        }

        private func read(_ items: [RecognizedItem], from scanner: DataScannerViewController) {
            for case .barcode(let barcode) in items {
                guard !isDone, let payload = barcode.payloadStringValue else { continue }
                if parent.onBarcode(payload) {
                    isDone = true
                    scanner.stopScanning()
                }
            }
        }
    }
}
