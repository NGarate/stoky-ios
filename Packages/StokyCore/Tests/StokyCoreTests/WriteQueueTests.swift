import Foundation
import Testing
import StokyAPI
@testable import StokyCore

/// The web's `offline.queue.test.ts`, and what a phone adds to it. Every case
/// is a way a real shop is lost or counted twice.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WriteQueueTests {
    let phone = Phone()
    var server: FakeServer { phone.server }

    // MARK: Sending

    @Test func sendsInOrderOneAtATimeWithTheReplayEnvelope() async throws {
        let queue = phone.open()
        let ids = [try queue.tick("a"), try queue.tick("b"), try queue.tick("c")]

        #expect(await queue.drain() == DrainReport(sent: 3))
        #expect(server.names == ["a", "b", "c"])
        #expect(server.received.map(\.id) == ids.map { $0.uuidString.lowercased() })
        #expect(server.received[0].path == "shopping.updateItem")
        #expect(server.received[0].body["json"]?["composedByUserId"] == "cuser1")
        #expect(queue.state.pending.isEmpty)
        #expect(queue.sync == .synced)
    }

    @Test func aDateIsStillADateAfterARelaunch() async throws {
        try phone.open().enqueue(
            Procedures.Inventory.addStock,
            AddStockInput(productId: "p", quantity: 1.1, unit: "kg", expirationDate: Date(timeIntervalSince1970: 0)),
            labelKey: "offline.addedStock")
        await phone.open().drain()

        let body = server.received[0].body
        #expect(body["meta"]?["values"]?["expirationDate"] == ["Date"])
        #expect(body["json"]?["expirationDate"] == "1970-01-01T00:00:00.000Z")
        #expect(body["json"]?["quantity"] == 1.1)
    }

    @Test func overlappingDrainsSendEachChangeOnce() async throws {
        let gate = Gate()
        server.answer = { _ in await gate.pass(); return .ok }
        let queue = phone.open()
        for name in ["a", "b", "c", "d"] { try queue.tick(name) }

        async let first = queue.drain()
        await gate.arrival()
        #expect(queue.sync == .syncing)
        async let second = queue.drain()
        async let third = queue.drain()
        for _ in 0..<100 { await Task.yield() }
        gate.open()

        let reports = await [first, second, third]
        #expect(reports.map(\.sent).sorted() == [0, 0, 4])
        #expect(server.names == ["a", "b", "c", "d"])
        #expect(server.mostConcurrent == 1)
        #expect(queue.state.pending.isEmpty)
    }

    @Test func aChangeMadeDuringADrainGoesWithIt() async throws {
        let queue = phone.open()
        server.answer = { received in
            if received.name == "a" { try queue.tick("b") }
            return .ok
        }
        try queue.tick("a")
        #expect(await queue.drain().sent == 2)
        #expect(queue.state.pending.isEmpty)
    }

    @Test func aLostReplyIsResentUnderTheSameKey() async throws {
        let queue = phone.open()
        let id = try queue.tick("a")
        try queue.tick("b")
        server.answer = { _ in throw URLError(.networkConnectionLost) }
        #expect(await queue.drain().sent == 0)
        #expect(queue.pendingNames == ["a", "b"])

        server.answer = { _ in .ok }
        #expect(await phone.open().drain().sent == 2)
        #expect(server.names == ["a", "a", "b"])
        #expect(server.received[0].id == id.uuidString.lowercased())
        #expect(server.applied.count == 2)
        #expect(server.received[0].body == server.received[1].body, "another body under one key is a 400")
    }

    // MARK: Answers, as the server gave them

    @Test func aSessionThatEndedKeepsEverything() async throws {
        let refused = try FakeServer.Answer.captured("401")
        server.answer = { _ in refused }
        let queue = phone.open()
        try queue.tick("a")
        try queue.tick("b")

        #expect(await queue.drain() == DrainReport(needsSignIn: true))
        #expect(await queue.drain() == DrainReport(needsSignIn: true))
        #expect(server.names == ["a"], "nothing more is sent until somebody signs in")
        #expect(queue.pendingNames == ["a", "b"])
        #expect(queue.sync == .needsSignIn)

        server.answer = { _ in .ok }
        queue.signedIn()
        #expect(await queue.drain().sent == 2)
    }

    @Test(arguments: [("403", FailureReason.refused), ("409", .needsReconciliation)])
    func aRefusalIsNamedAndTheRestGoesOn(contract: String, reason: FailureReason) async throws {
        let refused = try FakeServer.Answer.captured(contract)
        server.answer = { $0.name == "milk" ? refused : .ok }
        let queue = phone.open()
        try queue.consume("milk")
        try queue.tick("b")

        #expect(await queue.drain() == DrainReport(sent: 1))
        #expect(queue.failedNames == ["milk"])
        #expect(queue.reasons == [reason])
        #expect(phone.open().state.failed == queue.state.failed)
    }

    @Test func aThrottleIsAStrikeAndIsWaitedOut() async throws {
        let throttled = try FakeServer.Answer.captured("429")
        server.answer = { _ in throttled }
        let queue = phone.open()
        try queue.tick("a")

        #expect(await queue.drain() == DrainReport(retryIn: 3600))
        #expect(queue.state.pending[0].attempts == 1)

        phone.clock += 3599
        try queue.tick("b")
        #expect(await queue.drain() == DrainReport(retryIn: 1))
        #expect(server.received.count == 1, "each early try would be a strike")

        phone.clock += 1
        server.answer = { _ in .ok }
        #expect(await queue.drain().sent == 2)
    }

    @Test func aScanOverItsBudgetIsAQuestionAndHoldsNothingUp() async throws {
        let throttled = try FakeServer.Answer.captured("429")
        server.answer = { $0.path == "product.resolveScan" ? throttled : .ok }
        let queue = phone.open()
        try queue.enqueue(Procedures.Product.resolveScan, BarcodeInput(barcode: "8410000000017"), labelKey: "offline.scannedBarcode")
        try queue.tick("b")

        #expect(await queue.drain() == DrainReport(sent: 1))
        #expect(queue.reasons == [.needsReview])
    }

    @Test func eightStrikesExhaustAChangeAndTheNextIsSent() async throws {
        server.answer = { $0.name == "a" ? .refusal(503) : .ok }
        let queue = phone.open()
        try queue.tick("a")
        try queue.tick("b")
        for strike in 1...7 {
            #expect(await queue.drain().sent == 0)
            #expect(queue.state.pending[0].attempts == strike)
        }
        #expect(await queue.drain().sent == 1)
        #expect(queue.failedNames == ["a"])
        #expect(queue.reasons == [.exhausted])
    }

    @Test func badSignalNeverExhaustsAChangeButWaitsLonger() async throws {
        server.answer = { _ in throw URLError(.notConnectedToInternet) }
        let queue = phone.open()
        try queue.tick("a")

        // `random` is a half: of 2 s after one, of the 30 s ceiling after five.
        #expect(await queue.drain() == DrainReport(retryIn: 1))
        for _ in 0..<3 { await queue.drain() }
        #expect(await queue.drain() == DrainReport(retryIn: 15))
        phone.random = 0
        #expect(await queue.drain() == DrainReport(retryIn: 0.25), "never at once: that is a loop")
        phone.random = 0.5
        for _ in 0..<20 { await queue.drain() }
        #expect(queue.state.pending[0].attempts == 0)
        #expect(queue.sync == .pending, "no signal is not somebody else answering")

        server.answer = { $0.name == "a" ? .ok : .refusal(503) }
        try queue.tick("b")
        #expect(await queue.drain() == DrainReport(sent: 1, retryIn: 1), "any answer starts the wait again")
    }

    @Test func eightAnswersFromSomethingElseAreSaid() async throws {
        let queue = phone.open()
        try queue.tick("a")
        server.answer = { _ in .portal }
        for _ in 0..<7 { await queue.drain() }
        #expect(queue.sync == .pending)
        server.answer = { _ in throw URLError(.timedOut) }
        await queue.drain()
        #expect(queue.sync == .pending, "silence is not an answer")
        server.answer = { _ in FakeServer.Answer(status: 502, body: "Bad Gateway") }
        await queue.drain()
        #expect(queue.sync == .notStoky)
        #expect(queue.state.pending[0].attempts == 0)

        server.answer = { _ in .refusal(503) }
        await queue.drain()
        #expect(queue.sync == .pending, "Stoky answered, if only to say later")
    }

    // MARK: The undo window

    @Test func aHeldChangeWaitsAndNothingOvertakesIt() async throws {
        let queue = phone.open()
        let held = try queue.tick("a", hold: 10)
        try queue.tick("b")

        #expect(await queue.drain() == DrainReport(retryIn: 10))
        phone.clock += 4
        #expect(queue.holdRemaining(held) == 6)
        #expect(await phone.open().drain() == DrainReport(retryIn: 6), "a relaunch owes no second wait")
        #expect(server.received.isEmpty)

        phone.clock += 6
        #expect(queue.holdRemaining(held) == 0)
        #expect(await queue.drain().sent == 2)
        #expect(server.names == ["a", "b"])
    }

    @Test func takingAChangeBackLeavesNoTrace() async throws {
        let queue = phone.open()
        let id = try queue.tick("a", hold: 10)
        #expect(queue.cancel(id))
        #expect(!queue.cancel(id))
        #expect(phone.open().state.pending.isEmpty)
        #expect(await queue.drain() == DrainReport())
        #expect(server.received.isEmpty)
    }

    @Test func theChangeInFlightCannotBeTakenBack() async throws {
        let gate = Gate()
        server.answer = { _ in await gate.pass(); return .ok }
        let queue = phone.open()
        let a = try queue.tick("a", hold: 10), b = try queue.tick("b")
        try queue.tick("c")
        phone.clock += 10

        async let drain = queue.drain()
        await gate.arrival()
        phone.clock -= 5
        #expect(!queue.cancel(a))
        #expect(queue.holdRemaining(a) == 0)
        #expect(queue.cancel(b))
        gate.open()

        #expect(await drain.sent == 2)
        #expect(server.names == ["a", "c"])
        #expect(queue.state.pending.isEmpty)
    }

    // MARK: Dealing with what failed

    /// `a`, `b` and `c`, a second apart, all refused.
    private func refusedThree() async throws -> WriteQueue {
        server.answer = { _ in .refusal(403) }
        let queue = phone.open()
        for name in ["a", "b", "c"] {
            try queue.tick(name)
            phone.clock += 1
        }
        await queue.drain()
        server.answer = { _ in .ok }
        server.received = []
        return queue
    }

    @Test func aRetryGoesBackInTheOrderItWasMade() async throws {
        let queue = try await refusedThree()
        let ids = queue.state.failed.map(\.id)
        for id in ids.reversed() { queue.retry(id) }
        #expect(queue.state.pending.map(\.id) == ids)
        #expect(await queue.drain().sent == 3)
        #expect(server.names == ["a", "b", "c"])
        #expect(server.received.map(\.id) == ids.map { $0.uuidString.lowercased() })
    }

    @Test func aRetryDuringASendGoesBehindIt() async throws {
        let queue = try await refusedThree()
        let gate = Gate()
        server.answer = { _ in await gate.pass(); return .ok }
        try queue.tick("d")
        phone.clock += 1
        try queue.tick("e")

        async let drain = queue.drain()
        await gate.arrival()
        queue.retry(queue.state.failed[0].id)
        #expect(queue.pendingNames == ["d", "a", "e"])
        gate.open()
        #expect(await drain.sent == 3)
        #expect(server.names == ["d", "a", "e"])
    }

    @Test func aRetryClearsTheStrikes() async throws {
        server.answer = { _ in .refusal(500) }
        let queue = phone.open()
        let id = try queue.tick("a")
        for _ in 0..<8 { await queue.drain() }
        queue.retry(id)
        #expect(queue.state.pending.map(\.attempts) == [0])
        #expect(queue.state.failed.isEmpty)
    }

    @Test func aLaterEditMakesAFailedOneMoot() async throws {
        func edit(_ queue: WriteQueue, _ item: String, quantity: Double) throws {
            try queue.enqueue(Procedures.Shopping.updateItem,
                              UpdateShoppingItemInput(id: item, quantity: quantity, quantityUnit: "unidad"),
                              labelKey: "shopping.itemUpdated")
            phone.clock += 1
        }
        let queue = phone.open()
        server.answer = { _ in .refusal(403) }
        try edit(queue, "a", quantity: 3)
        try edit(queue, "b", quantity: 3)
        try queue.tick("a")
        phone.clock += 1
        await queue.drain()

        server.answer = { _ in .ok }
        try edit(queue, "a", quantity: 5)
        await queue.drain()
        // The other item, and the tick the later edit said nothing about.
        #expect(queue.state.failed.map(\.operation.input) == [
            ["id": "b", "quantity": 3, "quantityUnit": "unidad"], ["id": "a", "isChecked": true],
        ])

        server.answer = { _ in .refusal(403) }
        try edit(queue, "b", quantity: 5)
        await queue.drain()
        server.answer = { _ in .ok }
        queue.retry(queue.state.failed[0].id)
        #expect(await queue.drain().sent == 1)
        #expect(queue.failedNames == ["a", "b"], "an earlier edit supersedes nothing")
    }

    @Test func aDiscardCanBeUndoneInItsPlaceAndOnce() async throws {
        let queue = try await refusedThree()
        let before = queue.state.failed
        let discarded = try #require(queue.discard(before[1].id))
        #expect(queue.failedNames == ["a", "c"])
        #expect(queue.discard(before[1].id) == nil)

        queue.restore(discarded)
        queue.restore(discarded)
        #expect(queue.state.failed == before)
        #expect(phone.open().state.failed == before)
    }

    // MARK: Households

    @Test func aChangeFromAnotherHouseholdIsNotSent() async throws {
        try phone.open(household: "h1").tick("a")
        let queue = phone.open(household: "h2")
        try queue.tick("b")
        #expect(await queue.drain() == DrainReport(sent: 1))
        #expect(server.names == ["b"])
        #expect(queue.reasons == [.wrongHousehold])
    }

    @Test func aChangeMadeBeforeAnyHouseholdBelongsToTheFirst() async throws {
        let queue = phone.open(household: "")
        try queue.tick("a")
        queue.setHousehold("h1")
        #expect(phone.open(household: "").state.pending.map(\.householdId) == ["h1"])
        queue.setHousehold("h2")
        await queue.drain()
        #expect(server.received.isEmpty)
        #expect(queue.reasons == [.wrongHousehold])
    }

    @Test func nothingIsSentOrRefusedWhileTheHouseholdIsUnknown() async throws {
        try phone.open(household: "h1").tick("a")
        let queue = phone.open(household: "")
        #expect(await queue.drain() == DrainReport())
        #expect(queue.pendingNames == ["a"])
        queue.setHousehold("h1")
        #expect(await queue.drain().sent == 1)
    }

    @Test func aRestoredChangeIsBoundOnOpening() throws {
        try phone.open(household: "").tick("a")
        _ = phone.open(household: "h1")
        #expect(phone.open(household: "").state.pending.map(\.householdId) == ["h1"])
    }

    // MARK: Room

    @Test func aFullQueueRefusesTheNewestUntilThereIsRoom() async throws {
        let queue = phone.open()
        let first = try queue.tick("first")
        for index in 1..<WriteQueue.maxPending { try queue.tick("\(index)") }
        #expect(throws: EnqueueError.full) { try queue.tick("one too many") }
        #expect(queue.state.pending.count == WriteQueue.maxPending)
        #expect(queue.sync == .full)

        #expect(queue.cancel(first))
        #expect(queue.sync == .pending)
    }

    // MARK: Age

    @Test(arguments: [(79.0, true), (81.0, false)])
    func aChangeFirstSentLongAgoIsForAPersonToDecide(days: Double, resent: Bool) async throws {
        let queue = phone.open()
        try queue.tick("a")
        server.answer = { _ in throw URLError(.networkConnectionLost) }
        await queue.drain()
        server.answer = { _ in .ok }
        server.received = []

        phone.clock += days * day
        let later = phone.open()
        try later.tick("b")
        await later.drain()
        #expect(server.names == (resent ? ["a", "b"] : ["b"]))
        #expect(later.reasons == (resent ? [] : [.mayBeSaved]))
    }

    @Test func aChangeNeverSentGoesAtAnyAge() async throws {
        try phone.open().tick("a")
        phone.clock += 400 * day
        #expect(await phone.open().drain().sent == 1)
    }

    @Test func theFirstAttemptIsTheOneThatCounts() async throws {
        let started = phone.clock
        server.answer = { _ in throw URLError(.timedOut) }
        let queue = phone.open()
        try queue.tick("a")
        await queue.drain()
        phone.clock += 50 * day
        await queue.drain()
        #expect(phone.open().state.pending[0].firstAttemptAt == started)

        phone.clock += 31 * day
        await queue.drain()
        #expect(queue.reasons == [.mayBeSaved])
    }

    @Test func aPersonMaySendIfItWasNotSaved() async throws {
        server.answer = { _ in .refusal(403) }
        let queue = phone.open()
        let id = try queue.tick("a")
        await queue.drain()
        phone.clock += 81 * day
        server.answer = { _ in .ok }

        queue.retry(id)
        #expect(await queue.drain().sent == 0)
        #expect(queue.reasons == [.mayBeSaved], "retrying an old refusal asks first")

        queue.retry(id)
        #expect(await queue.drain().sent == 1)
        #expect(queue.state.failed.isEmpty)
    }

    // MARK: Accounts and sign-out

    @Test func accountsDoNotSeeEachOther() throws {
        try phone.open().tick("a")
        #expect(phone.open(user: "cuser2").state.pending.isEmpty)
        #expect(phone.open(server: "https://other.example.org").state.pending.isEmpty)
        #expect(phone.open(server: "https://Stoky.example.org/").state.pending.count == 1)
    }

    @Test func aDirectoryNameIsSafeAndSaysWhoseItIs() {
        let name = phone.directory(server: "http://192.168.8.2:3000", user: "../Ab/c").lastPathComponent
        #expect(name == "http%3A%2F%2F192.168.8.2%3A3000%20..%2F%41b%2Fc")
    }

    @Test func signingOutTakesTheDirectoryAway() async throws {
        let queue = phone.open()
        try queue.purgeAll()
        try queue.tick("a")
        try queue.purgeAll()
        #expect(!FileManager.default.fileExists(atPath: phone.directory().path))
        #expect(queue.sync == .synced)
    }

    @Test(arguments: [200, 401, 403, 503])
    func signingOutDuringASendWritesNothingBack(status: Int) async throws {
        let gate = Gate()
        server.answer = { _ in await gate.pass(); return status == 200 ? .ok : .refusal(status) }
        let queue = phone.open()
        try queue.tick("a")
        try queue.tick("b")

        async let drain = queue.drain()
        await gate.arrival()
        try queue.purgeAll()
        gate.open()
        _ = await drain

        #expect(server.names == ["a"])
        #expect(queue.sync == .synced)
        #expect(!FileManager.default.fileExists(atPath: phone.directory().path))
    }
}
