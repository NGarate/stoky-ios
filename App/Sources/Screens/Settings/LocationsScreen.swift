import StokyAPI
import StokyCore
import SwiftUI

/// Ubicaciones (`src/app/(dashboard)/settings/locations/page.tsx`).
struct LocationsScreen: View {
    private struct Editing: Identifiable {
        /// Nil for a new one.
        let location: StorageLocation?
        var id: String { location?.id ?? "" }
    }

    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @State private var tree = Loader(Procedures.Location.getTree)
    @State private var editing: Editing?
    @State private var isDeleting = false

    private var admin: Permission { session.permission(.admin) }

    var body: some View {
        let title = Messages.text("locations.title")
        PageScaffold(title: title, width: .form, onRefresh: { await tree.refresh() }) {
            SyncBanner()
            if let locations = tree.value {
                if admin == .allowed {
                    PageHeader(title: title, intro: Messages.text("locations.intro"), actions: { create(.primary) })
                } else {
                    PageHeader(title: title, intro: Messages.text("locations.intro"))
                }
                Staleness(loader: tree)
                if admin == .refused {
                    SettingsCard { Text(Messages.text("locations.readOnly")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground) }
                }
                content(LocationRows(locations))
            } else {
                PageHeader(title: title)
                PageState(phase: tree.phase) { Task { await tree.refresh() } }
            }
        }
        .task(id: tree.trigger(reads)) { await tree.load(from: reads) }
        .sheet(item: $editing) { shown in
            LocationForm(editing: shown.location, among: LocationRows(tree.value ?? [])) { name, parentId in
                await save(shown.location, name, parentId)
            }
        }
    }

    @ViewBuilder private func content(_ shown: LocationRows) -> some View {
        if shown.rows.isEmpty {
            if admin == .allowed {
                EmptyState(title: Messages.text("locations.noLocations"), message: Messages.text("locations.addFirst")) {
                    create(.outline)
                }
            } else {
                EmptyState(title: Messages.text("locations.noLocations"), message: Messages.text("locations.addFirst"))
            }
        }
        ForEach(shown.rows) { row in
            item(row.location, meta: shown.details(row.location).map { RowMeta(label: Messages.text($0.label), value: $0.value) })
                // Past four levels a phone has no width left to give.
                .padding(.leading, CGFloat(min(row.depth, 4)) * Spacing.l)
        }
    }

    @ViewBuilder private func item(_ location: StorageLocation, meta: [RowMeta]) -> some View {
        if admin == .allowed {
            ItemRow(title: location.name, meta: meta, actions: {
                Button(Messages.text("common.edit")) { editing = Editing(location: location) }
                    .buttonStyle(.stoky(.ghost, size: .small))
                    .accessibilityLabel(Text("\(Messages.text("common.edit")) \(location.name)"))
                Button(Messages.text("common.delete")) { delete(location) }
                    .buttonStyle(.stoky(.destructiveGhost, size: .small))
                    .accessibilityLabel(Text("\(Messages.text("common.delete")) \(location.name)"))
                    .disabled(isDeleting)
            })
        } else {
            ItemRow(title: location.name, meta: meta)
        }
    }

    private func create(_ variant: StokyButtonStyle.Variant) -> some View {
        Button(Messages.text("locations.create")) { editing = Editing(location: nil) }
            .buttonStyle(.stoky(variant, fullWidth: variant == .primary))
    }

    private func save(_ location: StorageLocation?, _ name: String, _ parentId: String?) async -> Phrase? {
        let failure = await session.saveLocation(location, name: name, parentId: parentId)
        if let failure {
            // Closed meanwhile: there is no form left to say it in.
            if editing == nil { session.notices.failed(failure) }
        } else {
            editing = nil
            session.notices.done(.web(location == nil ? "locations.created" : "locations.updated", ["name": .string(name)]))
        }
        return failure
    }

    private func delete(_ location: StorageLocation) {
        isDeleting = true
        Task {
            if let failure = await session.delete(location) {
                session.notices.failed(failure)
            } else {
                session.notices.done(.web("locations.deleted", ["name": .string(location.name)]))
            }
            isDeleting = false
        }
    }
}

private struct LocationForm: View {
    let editing: StorageLocation?
    let save: (String, String?) async -> Phrase?
    private let parents: [Choice<String?>]

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var parentId: String?
    @State private var failure: Phrase?
    @State private var isSaving = false

    init(editing: StorageLocation?, among locations: LocationRows, save: @escaping (String, String?) async -> Phrase?) {
        self.editing = editing
        self.save = save
        let top = LocationRows.mayBeAtTheTop(editing) ? [Choice<String?>(nil, Messages.text("locations.parentNone"))] : []
        parents = top + locations.parents(for: editing).map { Choice<String?>($0.id, $0.title) }
        _name = State(initialValue: editing?.name ?? "")
        _parentId = State(initialValue: editing?.parentId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Field(label: Messages.text("locations.name")) {
                TextField("", text: $name).stokyInput()
            }
            Field(label: Messages.text("locations.parent"), hint: Messages.text("locations.parentHint")) {
                MenuPicker(choices: parents, selection: $parentId)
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
        .stokySheet(title: Messages.text(editing == nil ? "locations.create" : "locations.edit"))
    }

    private func submit() {
        failure = nil
        isSaving = true
        Task {
            failure = await save(name, parentId)
            isSaving = false
        }
    }
}
