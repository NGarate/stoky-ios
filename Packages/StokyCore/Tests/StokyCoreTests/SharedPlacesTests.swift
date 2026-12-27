import StokyAPI
import Testing
@testable import StokyCore

/// `src/__tests__/unit/location-tree.test.ts` and `LocationPicker.test.tsx`.
struct SharedPlacesTests {
    private func location(_ id: String, in parent: String? = nil, holding count: Int? = nil) throws -> StorageLocation {
        let row: JSONValue = ["id": .string(id), "name": .string(id.uppercased()), "parentId": parent.map(JSONValue.string) ?? .null,
                              "_count": count.map { ["stockEntries": .number(Double($0))] } ?? .null]
        return try Procedures.Location.list.decode([row])[0]
    }

    @Test func aSoundTreeStaysAsItIs() throws {
        let rows = try [location("kitchen"), location("fridge", in: "kitchen"), location("drawer", in: "fridge")]
        #expect(LocationOption.drawnParents(rows) == ["fridge": "kitchen", "drawer": "fridge"])
    }

    @Test func aLoopGoesToTheTopAndWhatHangsBelowItStays() throws {
        let rows = try [location("a", in: "b"), location("b", in: "a"), location("below", in: "a"), location("deep", in: "below")]
        #expect(LocationOption.drawnParents(rows) == ["below": "a", "deep": "below"])
        #expect(try LocationOption.drawnParents([location("self", in: "self")]).isEmpty)
    }

    @Test func anOrphanGoesToTheTop() throws {
        #expect(try LocationOption.drawnParents([location("lost", in: "gone")]).isEmpty)
    }

    @Test func eachLocationIsFollowedByWhatIsInsideItAndNoneIsLost() throws {
        let rows = try [location("shelf", in: "larder"), location("kitchen"), location("larder"),
                    location("fridge", in: "kitchen", holding: 3), location("a", in: "b"), location("b", in: "a", holding: 0)]
        let options = LocationOption.tree(rows)
        #expect(options.map(\.id) == ["kitchen", "fridge", "larder", "shelf", "a", "b"])
        #expect(options.map(\.ancestors.count) == [0, 1, 0, 1, 0, 0])
        #expect(options[1].path == "KITCHEN → FRIDGE (3)")
        #expect(options[5].title == "B")
    }

    @Test func aShopIsMatchedAsTheSuggestionsAreAndAnythingElseIsNew() throws {
        var entry = StoreEntry(text: "  mercadóna ")
        #expect(entry.storeId == nil && entry.newName == "mercadóna")

        entry.stores = try Procedures.Store.list.decode([["id": "s1", "name": "Mercadona"], ["id": "s2", "name": "Día"]])
        #expect(entry.storeId == "s1" && entry.newName == nil)

        entry.text = " Lidl "
        #expect(entry.storeId == nil && entry.newName == "Lidl")
        entry.text = "  "
        #expect(entry.storeId == nil && entry.newName == nil)
    }
}
