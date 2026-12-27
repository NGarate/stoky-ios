import SwiftUI
import UIKit
import VisionKit

/// The system's document camera: it finds the ticket's edges and straightens it.
struct ReceiptsCamera: UIViewControllerRepresentable {
    enum End {
        case page(UIImage)
        case cancelled
        case failed
    }

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    /// Whoever presents it takes it away, whatever the end.
    let onEnd: (End) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onEnd: (End) -> Void

        init(onEnd: @escaping (End) -> Void) { self.onEnd = onEnd }

        // The protocol names no actor; UIKit calls it on the main one.

        nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                                      didFinishWith scan: VNDocumentCameraScan) {
            // A receipt is one photograph on the server: the first page.
            let page = scan.pageCount > 0 ? scan.imageOfPage(at: 0) : nil
            MainActor.assumeIsolated { onEnd(page.map { End.page($0) } ?? .cancelled) }
        }

        nonisolated func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            MainActor.assumeIsolated { onEnd(.cancelled) }
        }

        nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            MainActor.assumeIsolated { onEnd(.failed) }
        }
    }
}
