import StokyAPI
import StokyCore
import Testing

struct QueueTests {
    /// On the disk of iOS: `StokyCore`'s own tests run on Linux.
    @Test func aChangeNotSentIsThereAfterARelaunch() async throws {
        let phone = TestPhone()
        defer { phone.wipe() }
        let session = try await phone.signIn(phone.launch())
        phone.server.isReachable = false
        let id = try #require(session.write(
            Procedures.Shopping.updateItem, UpdateShoppingItemInput(id: "cfixture00000000000000034", isChecked: true),
            "offline.tickedOff", ["name": "Tomate"]))

        let again = try #require(phone.launch().active)
        #expect(again !== session)
        let change = try #require(again.queue.state.pending.first)
        #expect(again.queue.state.pending.count == 1)
        #expect(change.id == id)
        #expect(change.labelValues["name"] == "Tomate")
    }
}
