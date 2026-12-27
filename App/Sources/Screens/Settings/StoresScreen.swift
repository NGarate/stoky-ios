import StokyAPI
import StokyCore
import SwiftUI

/// Tiendas (`src/app/(dashboard)/settings/stores/page.tsx`).
struct StoresScreen: View {
    private struct Editing: Identifiable {
        /// Nil for a new one.
        let store: Store?
        var id: String { store?.id ?? "" }
    }

    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @State private var stores = Loader(Procedures.Store.list, StoreQuery())
    @State private var editing: Editing?
    @State private var isDeleting = false

    private var admin: Permission { session.permission(.admin) }

    var body: some View {
        let title = Messages.text("stores.title")
        PageScaffold(title: title, width: .form, onRefresh: { await stores.refresh() }) {
            SyncBanner()
            if let rows = stores.value {
                if admin == .allowed {
                    PageHeader(title: title, actions: { create(.primary) })
                } else {
                    PageHeader(title: title)
                }
                Staleness(loader: stores)
                if admin == .refused {
                    SettingsCard { Text(Messages.text("stores.readOnly")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground) }
                }
                if rows.isEmpty { empty }
                ForEach(rows) { item($0) }
            } else {
                PageHeader(title: title)
                PageState(phase: stores.phase) { Task { await stores.refresh() } }
            }
        }
        .task(id: stores.trigger(reads)) { await stores.load(from: reads) }
        .sheet(item: $editing) { shown in
            StoreForm(editing: shown.store) { name, address in await save(shown.store, name, address) }
        }
    }

    @ViewBuilder private var empty: some View {
        if admin == .allowed {
            EmptyState(title: Messages.text("stores.noStores"), message: Messages.text("stores.addFirst")) { create(.outline) }
        } else {
            EmptyState(title: Messages.text("stores.noStores"), message: Messages.text("stores.addFirst"))
        }
    }

    @ViewBuilder private func item(_ store: Store) -> some View {
        let address = store.address ?? ""
        let meta = address.isEmpty ? [] : [RowMeta(label: Messages.text("stores.address"), value: address)]
        if admin == .allowed {
            ItemRow(title: store.name, meta: meta, actions: {
                Button(Messages.text("common.edit")) { editing = Editing(store: store) }
                    .buttonStyle(.stoky(.ghost, size: .small))
                    .accessibilityLabel(Text("\(Messages.text("common.edit")) \(store.name)"))
                Button(Messages.text("common.delete")) { delete(store) }
                    .buttonStyle(.stoky(.destructiveGhost, size: .small))
                    .accessibilityLabel(Text("\(Messages.text("common.delete")) \(store.name)"))
                    .disabled(isDeleting)
            })
        } else {
            ItemRow(title: store.name, meta: meta)
        }
    }

    private func create(_ variant: StokyButtonStyle.Variant) -> some View {
        Button(Messages.text("stores.create")) { editing = Editing(store: nil) }
            .buttonStyle(.stoky(variant, fullWidth: variant == .primary))
    }

    private func save(_ store: Store?, _ name: String, _ address: String) async -> Phrase? {
        let failure = await session.saveStore(store, name: name, address: address)
        if let failure {
            // Closed meanwhile: there is no form left to say it in.
            if editing == nil { session.notices.failed(failure) }
        } else {
            editing = nil
            session.notices.done(.web(store == nil ? "stores.created" : "stores.updated", ["name": .string(name)]))
        }
        return failure
    }

    private func delete(_ store: Store) {
        isDeleting = true
        Task {
            if let failure = await session.delete(store) {
                session.notices.failed(failure)
            } else {
                session.notices.done(.web("stores.deleted", ["name": .string(store.name)]))
            }
            isDeleting = false
        }
    }
}

private struct StoreForm: View {
    let editing: Store?
    let save: (String, String) async -> Phrase?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var failure: Phrase?
    @State private var isSaving = false

    init(editing: Store?, save: @escaping (String, String) async -> Phrase?) {
        self.editing = editing
        self.save = save
        _name = State(initialValue: editing?.name ?? "")
        _address = State(initialValue: editing?.address ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Field(label: "\(Messages.text("stores.name")) *") {
                TextField("", text: $name).stokyInput()
            }
            Field(label: Messages.text("stores.address")) {
                TextField("", text: $address).stokyInput()
            }
            if let failure { DangerBox(Messages.text(failure)) }
            FlowLayout {
                Button(Messages.text("common.save"), action: submit)
                    .buttonStyle(.stoky())
                    .disabled(!SettingsName.isValid(name))
                Button(Messages.text("common.cancel")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
            }
            .disabled(isSaving)
        }
        .stokySheet(title: Messages.text(editing == nil ? "stores.create" : "stores.edit"))
    }

    private func submit() {
        failure = nil
        isSaving = true
        Task {
            failure = await save(name, address)
            isSaving = false
        }
    }
}
