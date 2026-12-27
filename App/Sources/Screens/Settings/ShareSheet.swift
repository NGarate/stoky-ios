import SwiftUI
import UIKit

/// The system's share sheet for a file that is made when it is asked for, which
/// `ShareLink` cannot wait for.
struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    /// Whether it went anywhere.
    let onEnd: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onEnd(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
