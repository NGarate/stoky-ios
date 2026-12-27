import StokyAPI
import Testing
@testable import StokyCore

/// `src/__tests__/components/LocationPicker.test.tsx`.
struct SharedPlacesTests {
    private func location(_ id: String, holding count: Int = 0, _ children: [JSONValue] = []) -> JSONValue {
        ["id": .string(id), "name": .string(id.uppercased()), "parentId": nil,
         "_count": ["stockEntries": .number(Double(count))], "children": .array(children)]
    }

    @Test func eachLocationIsFollowedByWhatIsInsideIt() throws {
        let tree = try Procedures.Location.getTree.decode([
            location("kitchen", [location("fridge", holding: 3, [location("drawer")])]), location("larder", [location("shelf")]),
        ])
        let options = LocationOption.flatten(tree)
        #expect(options.map(\.id) == ["kitchen", "fridge", "drawer", "larder", "shelf"])
        #expect(options.map(\.ancestors.count) == [0, 1, 2, 0, 1])
        #expect(options[1].path == "KITCHEN → FRIDGE (3)")
        #expect(options[2].path == "KITCHEN → FRIDGE → DRAWER")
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
