import SwiftUI

/// "Modo escaneo", on a stock form (`src/components/barcode/ScanMode.tsx`): each
/// product scanned is saved at once and the camera waits for the next. The form
/// keeps the switch, in `@AppStorage`, under the web's `stoky.scan-mode.add` or `.consume`.
struct ScanModeToggle: View {
    @Binding var isOn: Bool
    /// What a scan does on this screen.
    let hint: String
    /// The last save made this way, or "". Whoever scanned has said it aloud.
    let saved: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Checkbox(label: Messages.text("products.scanPick.scanMode"), hint: hint, isOn: $isOn)
            if !saved.isEmpty { Text(saved).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground) }
        }
    }
}
