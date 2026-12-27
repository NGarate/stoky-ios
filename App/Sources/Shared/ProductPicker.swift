import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// Choosing a product (`src/components/inventory/ProductPicker.tsx`): a search, the
/// camera beside it, and the menu of what matches. A code nobody has can be put on
/// a product already in the catalogue: it waits here until that one is chosen.
struct ProductPicker: View {
    let product: PickedProduct?
    /// What the product is chosen for on this screen.
    let hint: String
    var error: String?
    /// Also for a scanned product, before `onScanned`.
    let onChange: (PickedProduct?) -> Void
    /// Scan mode, or nil when it is off. Saves the product just read and returns
    /// the sentence that says so, and the camera waits for the next one; nil when
    /// it could not, and the camera closes over the form's errors.
    var onScanned: ((PickedProduct) async -> String?)?

    @Environment(ReadCache.self) private var reads
    @Environment(AccountSession.self) private var session
    @State private var list = Loader(Procedures.Product.list, ProductListInput(limit: 50), keepsPrevious: true)
    @State private var search = ""
    @State private var isScanning = false
    @State private var pendingCode: String?
    @State private var note: String?
    @State private var isSavingCode = false

    var body: some View {
        let shown = ProductChoices(list.value?.products ?? [], chosen: product, search: search)
        VStack(alignment: .leading, spacing: Spacing.l) {
            FieldRow {
                Field(label: Messages.text("inventory.picker.productSearchLabel")) {
                    TextField("", text: $search, prompt: .placeholder(Messages.text("inventory.picker.productSearchPlaceholder")))
                        .autocorrectionDisabled()
                        .stokyInput()
                }
                ScanButton { isScanning = true }
            }
            menu(shown)
            if let pendingCode { assignment(of: pendingCode, to: shown.chosen) }
            if let note { Text(note).font(.stokySmall).foregroundStyle(Color.stokyForeground) }
        }
        .task(id: list.trigger(reads)) { await list.load(from: reads) }
        .onChange(of: search) {
            let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
            list.input.search = text.isEmpty ? nil : text
        }
        .onChange(of: shown.exactMatch) { if let match = shown.exactMatch { written(match) } }
        .sheet(isPresented: $isScanning) {
            ScanProductSheet(onFound: { found in
                pendingCode = nil
                note = nil
                onChange(found)
            }, onAssign: { code in
                note = nil
                pendingCode = code
            }, onScanned: onScanned)
        }
    }

    private func menu(_ shown: ProductChoices) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Field(label: Messages.text("inventory.picker.productLabel"), hint: status(shown), error: error) {
                MenuPicker(
                    choices: [Choice(nil, Messages.text("inventory.picker.productPlaceholder"))] + shown.products.map { choice($0) },
                    selection: Binding(get: { product?.id }, set: { id in onChange(shown.products.first { $0.id == id }) })
                )
            }
            if list.value == nil, list.phase != .loading {
                SectionState(phase: list.phase) { Task { await list.refresh() } }
            }
        }
    }

    private func choice(_ product: PickedProduct) -> Choice<String?> {
        let title = product.brand.map {
            Messages.text("inventory.picker.productOption", ["name": product.name, "brand": $0])
        }
        return Choice(product.id, title ?? product.name)
    }

    /// Nil when the menu's own state, below it, says more.
    private func status(_ shown: ProductChoices) -> String? {
        if list.value == nil {
            return list.phase == .loading ? Messages.text("inventory.picker.loadingProducts") : nil
        }
        return shown.products.isEmpty ? Messages.text("inventory.picker.noProducts") : hint
    }

    /// A hand scanner wrote the code. The field is left empty for its next one.
    private func written(_ match: PickedProduct) {
        search = ""
        onChange(match)
        guard let onScanned else { return }
        Task {
            if let sentence = await onScanned(match) { AccessibilityNotification.Announcement(sentence).post() }
        }
    }

    // MARK: A code that waits for its product

    private func assignment(of code: String, to chosen: PickedProduct?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("products.scanPick.assignBanner", ["code": code]))
                .font(.stokyBody)
                .foregroundStyle(Color.stokyForeground)
            if let chosen, let old = chosen.barcode, old != code {
                Text(Messages.text("products.scanPick.assignReplaces", ["name": chosen.name, "code": old]))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
            FlowLayout {
                if let chosen {
                    Button(Messages.text("products.scanPick.assignSave", ["name": chosen.name])) { save(code, on: chosen) }
                        .buttonStyle(.stoky())
                }
                Button(Messages.text("products.scanPick.assignCancel")) { pendingCode = nil }
                    .buttonStyle(.stoky(.outline))
            }
            .disabled(isSavingCode)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyMuted, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
    }

    private func save(_ code: String, on product: PickedProduct) {
        isSavingCode = true
        Task {
            let result = await session.saveCode(code, on: product)
            isSavingCode = false
            if result.isSaved { pendingCode = nil }
            let said = Messages.text(result.note)
            note = said
            AccessibilityNotification.Announcement(said).post()
        }
    }
}
