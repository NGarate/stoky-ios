import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// Añadir stock and Apuntar consumo (`src/app/(dashboard)/inventory/add/page.tsx`
/// and `inventory/consume/page.tsx`): one form, two modes. Both go through the
/// queue, so a save is said with its undo and the form is ready for the next.
struct InventoryMoveScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(\.dismiss) private var dismiss
    @State private var move: InventoryMove
    @AppStorage private var isScanning: Bool

    private let adds: Bool

    init(_ mode: StockMove) {
        adds = mode == .add
        _move = State(initialValue: InventoryMove(adds: mode == .add))
        // One switch for each screen, under the web's own keys.
        _isScanning = AppStorage(wrappedValue: false, mode == .add ? "stoky.scan-mode.add" : "stoky.scan-mode.consume")
    }

    var body: some View {
        PageScaffold(title: text("title"), width: .form, refusals: move.attempts) {
            SyncBanner()
            PageHeader(title: text("title"), intro: text("intro"))
            if adds, !session.mayWrite(Procedures.Inventory.addStock) {
                EmptyState(title: Messages.app("inventory.addRefused"), message: Messages.app("inventory.addRefusedBody"))
            } else {
                form
            }
        }
        .task(id: move.stock?.trigger(reads)) { await move.stock?.load(from: reads) }
    }

    /// The two pages have the same keys, each under its own name.
    private func text(_ key: String) -> String { Messages.text("inventory.\(adds ? "add" : "consume").\(key)") }

    private func error(_ field: InventoryMoveForm.Field) -> String? {
        move.errors[field].map { Messages.text($0) }
    }

    @ViewBuilder private var form: some View {
        FormErrorSummary(title: text("errorTitle"), messages: move.reasons.map { Messages.text($0) }, refusals: move.attempts)
        ScanModeToggle(isOn: $isScanning,
                       hint: Messages.text(adds ? "products.scanPick.scanModeAddHint" : "products.scanPick.scanModeConsumeHint"),
                       saved: move.saved)
        ProductPicker(product: move.form.product, hint: text("productSelectHint"), error: error(.product),
                      onChange: { move.pick($0) },
                      onScanned: isScanning ? { await move.saveScanned($0, in: session, Messages.text) } : nil)
        if !adds { InventoryAvailable(text: move.available(in: session, Messages.text)) }
        Field(label: text("quantityLabel"), hint: text("quantityHint"), error: error(.quantity)) {
            TextField("", text: $move.form.quantity).keyboardType(.decimalPad).stokyInput()
        }
        if adds { purchase }
        Disclosure(summary: text("advancedSummary"), isExpanded: $move.showsMore) { more }
        FlowLayout {
            Button(text("submit")) { move.submit(in: session) }
                .buttonStyle(.stoky())
            Button(text("cancel")) { dismiss() }
                .buttonStyle(.stoky(.outline))
        }
    }

    @ViewBuilder private var purchase: some View {
        Field(label: text("expirationLabel"), hint: text("expirationHint")) {
            InventoryExpiryField(expiry: $move.form.expiry)
        }
        StoreSelector(label: text("storeLabel"), hint: text("storeHint"), error: error(.store), storeId: $move.form.storeId)
            .onChange(of: move.form.storeId) { move.priceOrStoreChanged() }
        Field(label: text("priceLabel"), hint: text("priceHint"), error: error(.price)) {
            TextField("", text: $move.form.price).keyboardType(.decimalPad).stokyInput()
        }
        .onChange(of: move.form.price) { move.priceOrStoreChanged() }
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Field(label: text("unitLabel"), hint: text("unitHint"), error: error(.unit)) {
                TextField("", text: $move.form.unit)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .stokyInput()
            }
            LocationPicker(label: text("locationLabel"), hint: text("locationHint"), locationId: $move.form.locationId)
            Field(label: text("noteLabel"), hint: text("noteHint"), error: error(.note)) {
                TextField("", text: $move.form.note, prompt: .placeholder(text("notePlaceholder")), axis: .vertical)
                    .lineLimit(3...)
                    .stokyInput(multiline: true)
            }
        }
    }
}

/// How much there is of the chosen product, said aloud when it changes.
private struct InventoryAvailable: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(Messages.text("inventory.consume.availableLabel")).font(.stokySmallMedium)
            Text(text).font(.stokySectionTitle)
        }
        .foregroundStyle(Color.stokyForeground)
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyMuted, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .onChange(of: text) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A day or none, in the box of a text field. The system's picker has no "none",
/// so it opens in a sheet and nothing is chosen until it is saved.
private struct InventoryExpiryField: View {
    @Binding var expiry: Date?
    @State private var isChoosing = false
    @State private var day = Date()

    var body: some View {
        let shown = expiry.map { Dates.day($0, .long) } ?? Messages.app("inventory.expiryChoose")
        Button {
            day = expiry ?? Date()
            isChoosing = true
        } label: {
            Text(shown)
                .foregroundStyle(expiry == nil ? Color.stokyMutedForeground : Color.stokyForeground)
                .modifier(BoxChrome(fill: .stokyBackground, focused: false))
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(shown))
        .sheet(isPresented: $isChoosing) {
            VStack(alignment: .leading, spacing: Spacing.l) {
                DatePicker(Messages.text("inventory.add.expirationLabel"), selection: $day, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Color.stokyPrimary)
                FlowLayout {
                    Button(Messages.text("common.save")) { choose(day) }
                        .buttonStyle(.stoky())
                    if expiry != nil {
                        Button(Messages.app("inventory.expiryClear")) { choose(nil) }
                            .buttonStyle(.stoky(.outline))
                    }
                }
            }
            .stokySheet(title: Messages.text("inventory.add.expirationLabel"))
        }
    }

    private func choose(_ day: Date?) {
        expiry = day
        isChoosing = false
    }
}
