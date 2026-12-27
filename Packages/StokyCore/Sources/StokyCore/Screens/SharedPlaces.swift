import Foundation
import StokyAPI

/// A shop as it is typed on a receipt (`src/app/(dashboard)/receipts/upload/page.tsx`):
/// one of the household's, or a new name the server creates with the receipt.
public struct StoreEntry: Equatable, Sendable {
    public var text: String
    /// The household's, once they are known. `StoreCombobox` sets them.
    public var stores: [Store] = []

    public init(text: String) { self.text = text }

    /// Matched as the suggestions are, so the shop marked as chosen is this one.
    public var storeId: String? {
        let typed = Suggestions.fold(text)
        return typed.isEmpty ? nil : stores.first { Suggestions.fold($0.name) == typed }?.id
    }

    public var newName: String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || storeId != nil ? nil : name
    }
}

/// One line of the location picker (`src/components/inventory/LocationPicker.tsx`).
public struct LocationOption: Identifiable, Hashable, Sendable {
    public let id: String
    /// With how many batches it holds: "Nevera (3)".
    public let title: String
    /// Outermost first: what the indentation shows, for who does not see it.
    public let ancestors: [String]

    /// "Cocina → Nevera (3)"
    public var path: String { (ancestors + [title]).joined(separator: " → ") }

    /// Each location followed by what is inside it, from `location.getTree`.
    public static func flatten(_ tree: [StorageLocation], inside ancestors: [String] = []) -> [LocationOption] {
        tree.flatMap { location in
            let count = location.count?.stockEntries ?? 0
            let title = count > 0 ? "\(location.name) (\(count))" : location.name
            return [LocationOption(id: location.id, title: title, ancestors: ancestors)]
                + flatten(location.children ?? [], inside: ancestors + [location.name])
        }
    }
}
