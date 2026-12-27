import AVFoundation
import StokyCore
import SwiftUI
import Vision
import VisionKit

/// The system's scanner over the live camera. `BarcodeScanner` draws what goes
/// around it, and decides whether it can be opened.
struct CameraView: UIViewControllerRepresentable {
    let isRunning: Bool
    let isBusy: Bool
    let continuous: Bool
    let justRead: String?
    let onCode: (String) -> Void
    let onUnavailable: (CameraProblem) -> Void

    /// What the web's reader takes that can hold a product's digits.
    private static let symbologies: [VNBarcodeSymbology] = [
        .ean13, .ean8, .upce, .code128, .code39, .code93, .itf14, .gs1DataBar, .gs1DataBarExpanded,
    ]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: Self.symbologies)],
            isGuidanceEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.update(self, scanner)
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: DataScannerViewControllerDelegate {
        private var view: CameraView
        private var gate: ScanGate

        init(_ view: CameraView) {
            self.view = view
            gate = ScanGate(continuous: view.continuous, justRead: view.justRead, at: Date())
        }

        func update(_ view: CameraView, _ scanner: DataScannerViewController) {
            self.view = view
            if view.isRunning, !scanner.isScanning {
                gate.reopen(at: Date())
                do { try scanner.startScanning() } catch { fail(.busy) }
            } else if !view.isRunning, scanner.isScanning {
                scanner.stopScanning()
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(addedItems)
        }

        /// The same item, moved: how the gate knows that it is still there.
        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(updatedItems)
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
        ) {
            fail(error == .cameraRestricted ? .denied : .missing)
        }

        private func read(_ items: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                guard let payload = barcode.payloadStringValue,
                      let code = gate.accept(payload, at: Date(), isBusy: view.isBusy) else { continue }
                view.onCode(code)
            }
        }

        private func fail(_ problem: CameraProblem) {
            // Not during the update of the view that hears it.
            Task { view.onUnavailable(problem) }
        }
    }
}

enum Camera {
    /// Asks for permission the first time. Nil when it can be opened.
    static func problem() async -> CameraProblem? {
        let isSupported = DataScannerViewController.isSupported
        var isAuthorized = false
        if isSupported { isAuthorized = await AVCaptureDevice.requestAccess(for: .video) }
        return CameraProblem(isSupported: isSupported, isAuthorized: isAuthorized,
                             isAvailable: DataScannerViewController.isAvailable)
    }

    static var hasTorch: Bool { AVCaptureDevice.default(for: .video)?.hasTorch ?? false }

    /// The scanner has no torch of its own, so it is the device's.
    /// - Returns: whether it did as asked.
    static func setTorch(_ isOn: Bool) -> Bool {
        let mode: AVCaptureDevice.TorchMode = isOn ? .on : .off
        guard let device = AVCaptureDevice.default(for: .video), device.isTorchAvailable, device.isTorchModeSupported(mode),
              (try? device.lockForConfiguration()) != nil else { return false }
        defer { device.unlockForConfiguration() }
        device.torchMode = mode
        return true
    }
}
