import XCTest
import StokyAPI
@testable import StokyCore

final class WriteQueueTests: XCTestCase {
    private func consume(_ product: String = "p1", household: String = "h1", hold: Date? = nil) -> QueuedOperation {
        QueuedOperation(path: "inventory.consumeStock",
                        input: ["productId": .string(product), "quantity": 1, "unit": "unidad"],
                        householdId: household, labelKey: "offline.consume", holdUntil: hold)
    }

    func testOnlyTheSixQueueablePathsAreAccepted() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in .null })
        try await queue.enqueue(consume())
        do {
            try await queue.enqueue(QueuedOperation(path: "inventory.adjustStock", input: [:], householdId: "h1", labelKey: "x"))
            XCTFail("adjustStock is not replayable and must not be queued")
        } catch let error as EnqueueError {
            XCTAssertEqual(error, .notQueueable("inventory.adjustStock"))
        }
    }

    func testFullQueueRefuses() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in .null })
        for _ in 0..<WriteQueue.maxPending { try await queue.enqueue(consume()) }
        do {
            try await queue.enqueue(consume())
            XCTFail("expected full")
        } catch let error as EnqueueError {
            XCTAssertEqual(error, .full)
        }
    }

    func testDrainSendsInOrderAndPersistsBeforeEachSend() async throws {
        let store = InMemoryQueueStore()
        let sent = Sent()
        let queue = WriteQueue(store: store, send: { op in await sent.record(op.id); return .null })
        let a = consume("a"), b = consume("b")
        try await queue.enqueue(a)
        try await queue.enqueue(b)
        let savesBefore = store.saves

        let report = await queue.drain(currentHouseholdId: "h1")

        XCTAssertEqual(report.sent, 2)
        let v1 = await sent.ids
        XCTAssertEqual(v1, [a.id, b.id])
        let v2 = await queue.pending
        XCTAssertEqual(v2, [])
        XCTAssertGreaterThanOrEqual(store.saves - savesBefore, 2, "the queue is written before every send")
    }

    func testHeldHeadStopsTheDrain() async throws {
        let clock = Date(timeIntervalSince1970: 1_000)
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in .null }, now: { clock })
        try await queue.enqueue(consume("a", hold: clock.addingTimeInterval(5)))
        try await queue.enqueue(consume("b"))

        let report = await queue.drain(currentHouseholdId: "h1")
        XCTAssertTrue(report.stoppedAtHold)
        XCTAssertEqual(report.sent, 0)
        let v3 = await queue.pending.count
        XCTAssertEqual(v3, 2, "nothing behind a held op may jump the line")
    }

    func testUnauthorizedStopsAndKeepsEverything() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(401) })
        try await queue.enqueue(consume("a"))
        try await queue.enqueue(consume("b"))

        let report = await queue.drain(currentHouseholdId: "h1")
        XCTAssertTrue(report.stoppedForAuth)
        let v4 = await queue.pending.count
        XCTAssertEqual(v4, 2)
        let v5 = await queue.failed
        XCTAssertEqual(v5, [])
    }

    func testTransportFailureIsNotAStrikeButAServerErrorIs() async throws {
        let flag = Flag()
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in
            if await flag.value { throw refusal(503) }
            throw URLError(.notConnectedToInternet)
        })
        try await queue.enqueue(consume())

        _ = await queue.drain(currentHouseholdId: "h1")
        let v6 = await queue.pending.first?.attempts
        XCTAssertEqual(v6, 0, "no response reached us")

        await flag.set(true)
        _ = await queue.drain(currentHouseholdId: "h1")
        let v7 = await queue.pending.first?.attempts
        XCTAssertEqual(v7, 1)
    }

    func testEighthServerFailureExhaustsTheOp() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(500, message: "boom") })
        try await queue.enqueue(consume())
        for _ in 0..<Classify.maxAttempts { _ = await queue.drain(currentHouseholdId: "h1") }

        let v8 = await queue.pending
        XCTAssertEqual(v8, [])
        let v9 = await queue.failed.first?.reason
        XCTAssertEqual(v9, .exhausted)
        let v10 = await queue.failed.first?.message
        XCTAssertEqual(v10, "boom")
    }

    func testThrottleSurfacesRetryAfter() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(429, retryAfter: 42) })
        try await queue.enqueue(consume())
        let report = await queue.drain(currentHouseholdId: "h1")
        XCTAssertEqual(report.retryAfter, 42)
        let v11 = await queue.pending.count
        XCTAssertEqual(v11, 1)
    }

    func testConflictOnConsumeNeedsReconciliationAndTheRestContinues() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { op in
            if op.input["productId"] == "a" { throw refusal(409, message: "Not enough stock available") }
            return .null
        })
        try await queue.enqueue(consume("a"))
        try await queue.enqueue(consume("b"))

        let report = await queue.drain(currentHouseholdId: "h1")
        XCTAssertEqual(report.sent, 1)
        let v12 = await queue.failed.map(\.reason)
        XCTAssertEqual(v12, [.needsReconciliation])
    }

    func testUnknownBarcodeNeedsReview() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(404) })
        try await queue.enqueue(QueuedOperation(path: "product.resolveScan", input: ["barcode": "8410000000017"],
                                                householdId: "h1", labelKey: "offline.scan"))
        _ = await queue.drain(currentHouseholdId: "h1")
        let v13 = await queue.failed.first?.reason
        XCTAssertEqual(v13, .needsReview)
    }

    func testPermanentRefusalsAreNamed() async throws {
        for (status, reason) in [(404, FailureReason.gone), (400, .invalid), (403, .refused)] {
            let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(status) })
            try await queue.enqueue(consume())
            _ = await queue.drain(currentHouseholdId: "h1")
            let v14 = await queue.failed.first?.reason
            XCTAssertEqual(v14, reason, "\(status)")
        }
    }

    func testOpsFromAnotherHouseholdFailWithoutBeingSent() async throws {
        let sent = Sent()
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { op in await sent.record(op.id); return .null })
        try await queue.enqueue(consume("a", household: "other"))
        try await queue.enqueue(consume("b", household: ""))

        let report = await queue.drain(currentHouseholdId: "h1")
        let v15 = await queue.failed.map(\.reason)
        XCTAssertEqual(v15, [.wrongHousehold])
        XCTAssertEqual(report.sent, 1, "an empty household id is allowed, as on the web")
    }

    func testRetryKeepsTheIdAndResetsAttempts() async throws {
        let queue = WriteQueue(store: InMemoryQueueStore(), send: { _ in throw refusal(403) })
        let op = consume()
        try await queue.enqueue(op)
        _ = await queue.drain(currentHouseholdId: "h1")
        try await queue.retry(id: op.id)

        let v16 = await queue.pending.map(\.id)
        XCTAssertEqual(v16, [op.id], "the same idempotency key, so the server can replay")
        let v17 = await queue.failed
        XCTAssertEqual(v17, [])
    }

    func testRestoreAndPurge() async throws {
        let store = InMemoryQueueStore()
        let first = WriteQueue(store: store, send: { _ in .null })
        try await first.enqueue(consume())

        let second = WriteQueue(store: store, send: { _ in .null })
        try await second.restore()
        let v18 = await second.pending.count
        XCTAssertEqual(v18, 1)

        try await second.purgeAll()
        let third = WriteQueue(store: store, send: { _ in .null })
        try await third.restore()
        let v19 = await third.pending
        XCTAssertEqual(v19, [])
    }

    func testProjectionAppliesAddsAndConsumesInUnits() {
        let add = QueuedOperation(path: "inventory.addStock", input: ["productId": "p", "quantity": 1, "unit": "docena"],
                                  householdId: "h1", labelKey: "x")
        let totals = Projection.stockTotals(["p": 2], pending: [add, consume("p")])
        XCTAssertEqual(totals["p"], 2 + 12 - 1)
        XCTAssertEqual(Projection.pendingProductIds([add]), ["p"])
    }

    func testBackoffIsFullJitterCappedAtThirtySeconds() {
        XCTAssertEqual(Backoff.delay(attempts: 0, random: { 0.5 }), 0.5)
        XCTAssertEqual(Backoff.delay(attempts: 3, random: { 0.5 }), 4)
        XCTAssertEqual(Backoff.delay(attempts: 10, random: { 1 - 1e-9 }), 29.999, accuracy: 0.001)
        XCTAssertEqual(Backoff.delay(attempts: -2, random: { 1 - 1e-9 }), 0.999, accuracy: 0.001)
    }

    func testClassifyTable() {
        XCTAssertEqual(Classify.outcome(of: URLError(.timedOut), path: "x"), .transient)
        XCTAssertEqual(Classify.outcome(of: refusal(408), path: "x"), .transient)
        XCTAssertEqual(Classify.outcome(of: refusal(409), path: "inventory.consumeStock"), .reconcile)
        XCTAssertEqual(Classify.outcome(of: refusal(409), path: "shopping.addItem"), .permanent)
        XCTAssertEqual(Classify.outcome(of: refusal(404), path: "product.resolveScan"), .review)
        XCTAssertEqual(Classify.outcome(of: refusal(404), path: "shopping.removeItem"), .permanent)
        XCTAssertEqual(Classify.outcome(of: TRPCClientError.unreadableResponse(status: 502, body: ""), path: "x"), .transient)
    }
}

private func refusal(_ status: Int, code: String = "ERR", message: String = "", retryAfter: Int? = nil) -> Error {
    TRPCClientError.server(TRPCError(code: code, httpStatus: status, message: message, retryAfter: retryAfter))
}

private actor Sent {
    var ids: [UUID] = []
    func record(_ id: UUID) { ids.append(id) }
}

private actor Flag {
    var value = false
    func set(_ new: Bool) { value = new }
}
