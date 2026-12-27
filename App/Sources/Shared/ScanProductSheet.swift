import Accessibility
import StokyCore
import SwiftUI

/// Scanning as a way to choose a product (`src/components/barcode/ScanProductDialog.tsx`).
/// A code the household does not know is a question, asked here: look it up, create
/// it, or say which product it belongs to.
///
///     .sheet(isPresented: $isScanning) { ScanProductSheet(onFound: { … }) }
struct ScanProductSheet: View {
    let onFound: (PickedProduct) -> Void
    /// Offered for an unknown code when present.
    var onAssign: ((String) -> Void)?
    /// Scan mode: `ProductPicker` says what it does.
    var onScanned: ((PickedProduct) async -> String?)?

    @Environment(AccountSession.self) private var session

    var body: some View {
        ScanProductPanel(session: session, onFound: onFound, onAssign: onAssign, onScanned: onScanned)
            .stokySheet(title: Messages.text("products.scanPick.title"))
    }
}

private struct ScanProductPanel: View {
    let onFound: (PickedProduct) -> Void
    let onAssign: ((String) -> Void)?
    let onScanned: ((PickedProduct) async -> String?)?

    @State private var scan: ProductScan
    @State private var typed = ""
    @State private var name = ""
    @State private var saved = ""
    @State private var justRead: String?
    @State private var isGone = false
    @Environment(\.dismiss) private var dismiss

    init(session: AccountSession, onFound: @escaping (PickedProduct) -> Void, onAssign: ((String) -> Void)?,
         onScanned: ((PickedProduct) async -> String?)?) {
        _scan = State(initialValue: ProductScan(session))
        self.onFound = onFound
        self.onAssign = onAssign
        self.onScanned = onScanned
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            switch scan.phase {
            case .scanning, .looking:
                if !saved.isEmpty { Text(saved).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground) }
                // Kept while it looks: a camera that starts again would read the same packet twice.
                BarcodeScanner(typed: $typed, continuous: onScanned != nil, isBusy: scan.phase != .scanning, justRead: justRead) { code in
                    saved = ""
                    find { await scan.look(code) }
                }
                if case .looking(let code) = scan.phase { status(looking(code)) }
            case .failed(let code):
                status(Messages.text("products.scanPick.failed"), color: .stokyDangerForeground)
                Button(Messages.text("products.scanPick.retry")) { find { await scan.look(code) } }
                    .buttonStyle(.stoky())
            case .unknown(let code):
                unknown(code)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { isGone = true }
        .onChange(of: scan.phase) { announce() }
        .onChange(of: scan.problem) { if let problem = scan.problem { say(Messages.text(problem)) } }
        .onChange(of: scan.lookupMissed) { if scan.lookupMissed { say(Messages.text("products.scanPick.lookupNotFound")) } }
    }

    @ViewBuilder private func unknown(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(unknownTitle(code))
                .font(.stokyBodyMedium)
                .foregroundStyle(Color.stokyHeading)
                .accessibilityAddTraits(.isHeader)
            status(Messages.text("products.scanPick.unknownBody"))
        }
        if scan.lookupMissed {
            status(Messages.text("products.scanPick.lookupNotFound"), color: .stokyForeground)
        } else {
            Button(Messages.text(scan.work == .lookup ? "products.scanPick.lookupWorking" : "products.scanPick.lookup")) {
                find { await scan.lookUpOutside() }
            }
            .buttonStyle(.stoky(.outline))
            .disabled(scan.work != nil)
        }
        Field(label: Messages.text("products.scanPick.nameLabel")) {
            TextField("", text: $name).stokyInput().submitLabel(.done).onSubmit(create)
        }
        Button(Messages.text("products.scanPick.create"), action: create)
            .buttonStyle(.stoky())
            .disabled(scan.work != nil || trimmedName.isEmpty)
        if let onAssign {
            Button(Messages.text("products.scanPick.assign")) {
                onAssign(code)
                dismiss()
            }
            .buttonStyle(.stoky(.outline))
            .disabled(scan.work != nil)
        }
        if let problem = scan.problem { status(Messages.text(problem), color: .stokyDangerForeground) }
        Button(Messages.text("products.scanPick.scanAgain")) {
            restart()
        }
        .buttonStyle(.stoky(.ghost))
        .disabled(scan.work != nil)
    }

    private func status(_ text: String, color: Color = .stokyMutedForeground) -> some View {
        Text(text).font(.stokySmall).foregroundStyle(color)
    }

    // MARK: What a tap does

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func create() {
        guard !trimmedName.isEmpty else { return }
        find { await scan.create(named: trimmedName) }
    }

    /// What a step found is chosen, and in scan mode saved before the next.
    private func find(_ step: @escaping () async -> PickedProduct?) {
        Task {
            // Closed meanwhile is "never mind".
            guard let product = await step(), !isGone else { return }
            onFound(product)
            guard let onScanned, let sentence = await onScanned(product) else {
                dismiss()
                return
            }
            say(sentence)
            justRead = product.barcode
            restart()
            saved = sentence
        }
    }

    private func restart() {
        typed = ""
        name = ""
        saved = ""
        scan.restart()
    }

    // MARK: What VoiceOver hears

    private func looking(_ code: String) -> String { Messages.text("products.scanPick.looking", ["code": code]) }
    private func unknownTitle(_ code: String) -> String { Messages.text("products.scanPick.unknownTitle", ["code": code]) }

    private func announce() {
        switch scan.phase {
        case .scanning: break
        case .looking(let code): say(looking(code))
        case .unknown(let code): say(unknownTitle(code))
        case .failed: say(Messages.text("products.scanPick.failed"))
        }
    }

    private func say(_ text: String) { AccessibilityNotification.Announcement(text).post() }
}
