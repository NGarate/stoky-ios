import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ubicaciones and Tiendas (`LocationsPage.test.tsx`, `StoresPage.test.tsx`).
@MainActor
struct SettingsPlacesTests {
    private let phone = SignInPhone()
    /// Cocina, and Nevera inside it with two entries.
    private let tree: [StorageLocation]

    init() throws { tree = try captured(Procedures.Location.getTree) }

    /// Cocina › Nevera › Cajón, and Trastero.
    private var deep: [StorageLocation] {
        var kitchen = tree[0], fridge = tree[0].children![0], drawer = fridge, storage = tree[0]
        (drawer.id, drawer.name, drawer.parentId) = ("drawer", "Cajón", fridge.id)
        (storage.id, storage.name, storage.children) = ("storage", "Trastero", [])
        fridge.children = [drawer]
        kitchen.children = [fridge]
        return [kitchen, storage]
    }

    @Test func theTreeReadsParentFirst() {
        let rows = LocationRows(deep).rows
        #expect(rows.map(\.location.name) == ["Cocina", "Nevera", "Cajón", "Trastero"])
        #expect(rows.map(\.depth) == [0, 1, 2, 0])
    }

    @Test func aRowSaysOnlyWhatIsTrueOfIt() {
        let shown = LocationRows(tree)
        #expect(shown.details(shown.rows[0].location).map { "\($0.label) \($0.value)" } == ["locations.contains 1"])
        #expect(shown.details(shown.rows[1].location).map { "\($0.label) \($0.value)" }
            == ["locations.stored 2", "locations.inside Cocina"])
        #expect(LocationRows(deep).details(deep[1]).isEmpty)
    }

    /// The server refuses a move into itself or into what it holds.
    @Test func aLocationIsNotOfferedItsOwnBranch() {
        let shown = LocationRows(deep)
        #expect(shown.parents(for: nil).map(\.title) == ["Cocina", "— Nevera", "— — Cajón", "Trastero"])
        #expect(shown.parents(for: shown.rows[1].location).map(\.title) == ["Cocina", "Trastero"])
        #expect(shown.parents(for: shown.rows[0].location).map(\.title) == ["Trastero"])
    }

    @Test func theTopIsOnlyForWhatIsThere() {
        let rows = LocationRows(tree).rows
        #expect(LocationRows.mayBeAtTheTop(nil))
        #expect(LocationRows.mayBeAtTheTop(rows[0].location))
        #expect(!LocationRows.mayBeAtTheTop(rows[1].location))
    }

    @Test func whatIsSentIsWhatTheWebSends() async throws {
        let session = try await phone.session(role: "ADMIN")
        for name in ["location.create", "location.update", "store.create", "store.update"] {
            phone.server.answers[name] = try .contract(name)
        }
        var drawer = tree[0]
        drawer.id = "cfixture00000000000000052"
        #expect(await session.saveLocation(nil, name: " Cajón ", parentId: "cfixture00000000000000014") == nil)
        #expect(phone.server.sent("location.create") == (try request("location.create")))
        #expect(await session.saveLocation(drawer, name: "Cajón de verduras", parentId: "cfixture00000000000000015") == nil)
        #expect(phone.server.sent("location.update") == (try request("location.update")))

        var bakery = try captured(Procedures.Store.list)[0]
        bakery.id = "cfixture00000000000000053"
        #expect(await session.saveStore(nil, name: "Panadería", address: "Plaza 2") == nil)
        #expect(phone.server.sent("store.create") == (try request("store.create")))
        #expect(await session.saveStore(bakery, name: "Panadería Sol", address: "Plaza 3") == nil)
        #expect(phone.server.sent("store.update") == (try request("store.update")))
    }

    /// "Todavía tiene algo dentro" only where the server said so.
    @Test func aRefusedDeletionIsNotExplainedByAGuess() async throws {
        let session = try await phone.session(role: "ADMIN")
        let store = try captured(Procedures.Store.list)[0]
        for (answer, key) in [(ScriptedServer.Answer.no(409, "CONFLICT"), "deleteFailed"), (.no(403, "FORBIDDEN"), "deleteFailedUnknown")] {
            phone.server.answers = ["location.delete": answer, "store.delete": answer]
            #expect(await session.delete(tree[0]) == .web("locations.\(key)", ["name": "Cocina"]))
            #expect(await session.delete(store) == .web("stores.\(key)", ["name": "Frutería"]))
        }
        phone.server.answers = [:]
        #expect(await session.delete(store) == nil)
        #expect(phone.server.changes.last == store.id)
        #expect(session.notices.visible.isEmpty)
    }
}
