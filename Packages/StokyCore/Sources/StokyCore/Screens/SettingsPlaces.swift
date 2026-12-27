import Foundation
import StokyAPI

/// Ubicaciones (`src/app/(dashboard)/settings/locations/page.tsx`): the tree as
/// the rows it reads as, each location right before what is inside it.
public struct LocationRows {
    public struct Row: Identifiable, Sendable {
        public let location: StorageLocation
        public let depth: Int
        public var id: String { location.id }
    }

    public let rows: [Row]
    private let names: [String: String]

    public init(_ tree: [StorageLocation]) {
        rows = Self.flatten(tree, depth: 0)
        names = Dictionary(rows.map { ($0.id, $0.location.name) }, uniquingKeysWith: { first, _ in first })
    }

    private static func flatten(_ locations: [StorageLocation], depth: Int) -> [Row] {
        locations.flatMap { [Row(location: $0, depth: depth)] + flatten($0.children ?? [], depth: depth + 1) }
    }

    /// Only what is true of the row, never a zero. The label is the web's key.
    public func details(_ location: StorageLocation) -> [(label: String, value: String)] {
        var details: [(label: String, value: String)] = []
        if let stored = location.count?.stockEntries, stored > 0 { details.append(("locations.stored", "\(stored)")) }
        if let children = location.children, !children.isEmpty { details.append(("locations.contains", "\(children.count)")) }
        if let parent = location.parentId.flatMap({ names[$0] }) { details.append(("locations.inside", parent)) }
        return details
    }

    /// Where a location may be: not in itself nor in what it holds, which the
    /// server refuses. The depth is spelt out, as a menu has no indentation.
    public func parents(for editing: StorageLocation?) -> [(id: String, title: String)] {
        let own = Set(Self.flatten(editing.map { [$0] } ?? [], depth: 0).map(\.id))
        return rows.filter { !own.contains($0.id) }
            .map { ($0.id, String(repeating: "— ", count: $0.depth) + $0.location.name) }
    }

    /// Whether "No está dentro de ninguna" is a choice. Not for one that is
    /// inside another: `location.update` has no way to take it out, and answers
    /// that all went well (the web offers it, and nothing happens).
    public static func mayBeAtTheTop(_ editing: StorageLocation?) -> Bool { editing?.parentId == nil }
}

/// What the buttons of Ubicaciones and Tiendas do.
extension AccountSession {
    /// Creates one, or changes `editing`.
    public func saveLocation(_ editing: StorageLocation?, name: String, parentId: String?) async -> Phrase? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return await settle(refused: { _ in .web("locations.saveFailed") }) {
            if let editing {
                _ = try await client.call(Procedures.Location.update, UpdateLocationInput(id: editing.id, name: name, parentId: parentId))
            } else {
                _ = try await client.call(Procedures.Location.create, CreateLocationInput(name: name, parentId: parentId))
            }
        }
    }

    /// Without asking and without an undo, as on the web: the server refuses one
    /// that has anything inside.
    public func delete(_ location: StorageLocation) async -> Phrase? {
        await settle(refused: { Self.deletion("locations", location.name, $0) }) {
            _ = try await client.call(Procedures.Location.delete, ByID(id: location.id))
        }
    }

    public func saveStore(_ editing: Store?, name: String, address: String) async -> Phrase? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return await settle(refused: { _ in .web("stores.saveFailed") }) {
            if let editing {
                _ = try await client.call(Procedures.Store.update, UpdateStoreInput(id: editing.id, name: name, address: address))
            } else {
                _ = try await client.call(Procedures.Store.create, CreateStoreInput(name: name, address: address))
            }
        }
    }

    public func delete(_ store: Store) async -> Phrase? {
        await settle(refused: { Self.deletion("stores", store.name, $0) }) {
            _ = try await client.call(Procedures.Store.delete, ByID(id: store.id))
        }
    }

    /// "Todavía tiene algo dentro" is true of a CONFLICT and a guess about
    /// anything else.
    private static func deletion(_ noun: String, _ name: String, _ no: TRPCError) -> Phrase {
        .web(no.code == "CONFLICT" ? "\(noun).deleteFailed" : "\(noun).deleteFailedUnknown", ["name": .string(name)])
    }
}
