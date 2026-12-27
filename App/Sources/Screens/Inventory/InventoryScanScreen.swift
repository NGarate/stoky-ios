import Accessibility
import StokyCore
import SwiftUI

/// Escanear código de barras (`src/app/(dashboard)/products/scan/page.tsx`): a
/// code becomes its product, a form for a new one, or a change that waits.
struct InventoryScanScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @State private var scan = InventoryScan()

    private var title: String { Messages.text("products.scan.title") }

    var body: some View {
        PageScaffold(title: title, width: .form) {
            SyncBanner()
            PageHeader(title: title)
            if let code = scan.looking { lookingUp(code) }
            BarcodeScanner(typed: $scan.typed, error: scan.problem.map { Messages.text($0) },
                           continuous: true, isBusy: scan.looking != nil) { look(up: $0) }
        }
        .onChange(of: scan.looking) {
            if scan.looking != nil { AccessibilityNotification.Announcement(Messages.text("products.scan.processing")).post() }
        }
    }

    /// Above the camera, which stays on: starting it again takes a second.
    private func lookingUp(_ code: String) -> some View {
        HStack(spacing: Spacing.m) {
            ProgressView().tint(Color.stokyPrimary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(Messages.text("products.scan.processing")).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground)
                Text(code).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyMuted, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .accessibilityElement(children: .combine)
    }

    private func look(up code: String) {
        Task {
            // In its place: a scan is a step on the way somewhere, and going
            // back leads to where it began.
            switch await scan.look(up: code, in: session) {
            case .product(let id): navigator.replace(.scan, with: .product(id: id))
            case .newProduct(let barcode): navigator.replace(.scan, with: .newProduct(barcode: barcode))
            case nil: break
            }
        }
    }
}
