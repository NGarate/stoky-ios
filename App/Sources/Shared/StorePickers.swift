import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// One of the household's shops, or none (`src/components/store/StoreSelector.tsx`).
struct StoreSelector: View {
    let label: String
    var hint: String?
    var error: String?
    @Binding var storeId: String?

    @Environment(ReadCache.self) private var reads
    @State private var stores = Loader(Procedures.Store.list, StoreQuery())

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Field(label: label, hint: hint, error: error) {
                MenuPicker(
                    choices: [Choice(nil, Messages.text("stores.select"))] + (stores.value ?? []).map { Choice($0.id, $0.name) },
                    selection: $storeId
                )
                .disabled(stores.value == nil)
            }
            if stores.value == nil, stores.phase != .loading {
                SectionState(phase: stores.phase) { Task { await stores.refresh() } }
            }
        }
        .task(id: stores.trigger(reads)) { await stores.load(from: reads) }
    }
}

/// The shop of a receipt, typed (`src/app/(dashboard)/receipts/upload/page.tsx`):
/// one of the household's, or a new name that is created with it. Without the
/// list it is a plain field, and the server matches the name.
struct StoreCombobox: View {
    @Binding var entry: StoreEntry
    var hint: String?
    /// The web's sentence for a name the household does not have, with `{name}`.
    let newStoreKey: String

    @Environment(ReadCache.self) private var reads
    @State private var stores = Loader(Procedures.Store.list, StoreQuery())

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Combobox(label: Messages.text("receipts.uploadStoreLabel"), hint: hint, text: $entry.text,
                     options: entry.stores.map(\.name), listLabel: Messages.text("receipts.uploadStoreList"))
            if let name = entry.newName {
                Text(Messages.text(newStoreKey, ["name": name])).font(.stokySmall).foregroundStyle(Color.stokyForeground)
            }
        }
        .task(id: stores.trigger(reads)) { await stores.load(from: reads) }
        .onChange(of: stores.value, initial: true) { entry.stores = stores.value ?? [] }
    }
}
