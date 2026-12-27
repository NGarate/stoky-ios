import Foundation
import Testing
import StokyAPI
@testable import StokyCore

/// The web's table (`offline.classify.test.ts`), plus what D10 adds.
struct ClassifyTests {
    @Test(arguments: [
        (401, "shopping.updateItem", MutationOutcome.auth),
        (401, "inventory.consumeStock", .auth),
        (401, "product.resolveScan", .auth),
        (409, "inventory.consumeStock", .reconcile),
        (409, "shopping.updateItem", .permanent),
        (409, "shopping.addItem", .permanent),
        (409, "shopping.removeItem", .permanent),
        (409, "inventory.addStock", .permanent),
        (409, "product.resolveScan", .permanent),
        (404, "product.resolveScan", .review),
        (404, "shopping.updateItem", .permanent),
        (404, "shopping.removeItem", .permanent),
        (404, "inventory.consumeStock", .permanent),
        (429, "product.resolveScan", .review),
        (429, "shopping.updateItem", .transient),
        (429, "inventory.consumeStock", .transient),
        (408, "product.resolveScan", .transient),
        (408, "shopping.updateItem", .transient),
        (425, "shopping.updateItem", .transient),
        (500, "shopping.updateItem", .transient),
        (502, "product.resolveScan", .transient),
        (503, "shopping.updateItem", .transient),
        (504, "shopping.updateItem", .transient),
        (400, "shopping.updateItem", .permanent),
        (403, "shopping.updateItem", .permanent),
        (412, "shopping.updateItem", .permanent),
        (422, "shopping.updateItem", .permanent),
    ])
    func verdicts(status: Int, path: String, expected: MutationOutcome) {
        let error = TRPCClientError.server(TRPCError(code: "X", httpStatus: status, message: ""))
        #expect(Classify.outcome(of: error, path: path) == expected)
    }

    @Test(arguments: [200, 302, 401, 403, 404, 413, 429, 502])
    func whatIsNotStokySaysNothingAboutTheChange(status: Int) {
        let error = TRPCClientError.notTRPC(status: status, body: "<html>")
        #expect(Classify.outcome(of: error, path: "inventory.consumeStock") == .noAnswer)
    }

    @Test func aTransportFailureIsNoAnswer() {
        #expect(Classify.outcome(of: URLError(.timedOut), path: "x") == .noAnswer)
        #expect(Classify.outcome(of: CancellationError(), path: "x") == .noAnswer)
    }

    @Test func anUnreadableSuccessWasApplied() {
        let error = TRPCClientError.decoding(path: "x", underlying: SuperJSON.Failure.malformed)
        #expect(Classify.outcome(of: error, path: "x") == .applied)
    }

    @Test func backoffIsFullJitterCappedAtThirtySeconds() {
        #expect(Backoff.delay(attempts: 0, random: { 0.5 }) == 0.5)
        #expect(Backoff.delay(attempts: 3, random: { 0.5 }) == 4)
        #expect(Backoff.delay(attempts: 10, random: { 0.5 }) == 15)
        #expect(Backoff.delay(attempts: -2, random: { 0.5 }) == 0.5)
    }
}
