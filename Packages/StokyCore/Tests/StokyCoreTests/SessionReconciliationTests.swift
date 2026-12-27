import Foundation
import Testing
import StokyAPI
@testable import StokyCore

@MainActor
struct SessionReconciliationTests {
    private let phone = SignInPhone()
    private var server: ScriptedServer { phone.server }

    private func product(stock: String) -> ScriptedServer.Answer {
        .init(body: """
        {"result":{"data":{"json":{"id":"milk","name":"Leche","defaultUnit":"L","totalStock":"\(stock)",\
        "createdAt":"2026-01-02T10:00:00.000Z","updatedAt":"2026-01-02T10:00:00.000Z"},\
        "meta":{"values":{"createdAt":["Date"],"updatedAt":["Date"],"totalStock":[["custom","decimal"]]}}}}}
        """)
    }

    /// A consumption of 2 that the server refused, with `stock` left there.
    private func refused(stock: String = "0.3", role: String = "MEMBER") async throws -> (AccountSession, Reconciliation) {
        let session = try await phone.session(role: role)
        server.answers = ["inventory.consumeStock": .refusal(409), "product.getById": product(stock: stock),
                          "inventory.adjustStock": .init(body: #"{"result":{"data":{"json":[]}}}"#)]
        session.consume("milk", 2)
        await settle()
        let change = try #require(session.queue.state.failed.first)
        #expect(change.reason == .needsReconciliation)
        let question = Reconciliation(change, in: session)
        await question.load()
        return (session, question)
    }

    private var adjustments: [JSONValue] {
        server.calls(to: "adjustStock").compactMap { try? JSONValue.parse($0.httpBody ?? Data())["json"] }
    }

    @Test func theCountBecomesTheDifference() async throws {
        let (session, question) = try await refused()
        #expect(question.refused == .web("offline.reconcileBody", ["quantity": 2, "unit": "L", "name": "Leche"]))
        #expect(!question.canSave)
        question.counted = " 0,1 "
        #expect(question.canSave)
        await question.save(reason: "Ajuste")
        // The screens refetch.
        #expect(session.reads.mark == 1)
        let sent = try #require(adjustments.first)
        // Not -0.19999999999999998.
        #expect(sent["quantity"] == -0.2)
        #expect(sent["expectedStock"] == 0.3)
        #expect(sent["unit"] == "L")
        #expect(sent["reason"] == "Ajuste")
        #expect(question.isDone)
        // Answered, not dropped: no undo is offered.
        #expect(session.failed == [])
        #expect(session.notices.visible.isEmpty)
    }

    @Test(arguments: ["", "dos", "-1", "inf", "nan"])
    func onlyAnAmountCanBeSaved(text: String) async throws {
        let (_, question) = try await refused()
        question.counted = text
        #expect(!question.canSave)
        await question.save(reason: "Ajuste")
        #expect(adjustments.isEmpty)
    }

    /// The server refuses an adjustment of zero.
    @Test func aCountThatAgreesIsAnAnswerToo() async throws {
        let (session, question) = try await refused(stock: "3")
        question.counted = "3"
        await question.save(reason: "Ajuste")
        #expect(adjustments.isEmpty)
        #expect(question.isDone)
        #expect(session.failed == [])
    }

    /// Somebody else moved the stock: the same count, against what is there now.
    @Test func aRefusalStartsAgainFromWhatTheServerHolds() async throws {
        let (session, question) = try await refused(stock: "3")
        server.answers["inventory.adjustStock"] = .refusal(409)
        server.answers["product.getById"] = product(stock: "4")
        question.counted = "1"
        await question.save(reason: "Ajuste")
        #expect(question.failure == .notSaved)
        #expect(!question.isDone)
        #expect(session.failed == ["milk"])

        server.answers["inventory.adjustStock"] = .init(body: #"{"result":{"data":{"json":[]}}}"#)
        await question.save(reason: "Ajuste")
        #expect(adjustments.map { $0["quantity"] } == [-2, -3])
        #expect(question.isDone)
    }

    /// It landed and its answer was lost.
    @Test func anAdjustmentThatLandedIsNotMadeTwice() async throws {
        let (_, question) = try await refused(stock: "3")
        server.answers["inventory.adjustStock"] = .init(failure: .networkConnectionLost)
        server.answers["product.getById"] = product(stock: "1")
        question.counted = "1"
        await question.save(reason: "Ajuste")
        #expect(question.failure == .notSaved)
        await question.save(reason: "Ajuste")
        #expect(adjustments.count == 1)
        #expect(question.isDone)
    }

    @Test func aProductThatCannotBeReadCanBeAskedForAgain() async throws {
        let (_, question) = try await refused()
        let other = Reconciliation(try #require(phone.launch().active?.queue.state.failed.first), in: try #require(phone.launch().active))
        server.answers["product.getById"] = .offline
        await other.load()
        #expect(other.failure == .notLoaded)
        other.counted = "1"
        #expect(!other.canSave)
        // One that had been read stays.
        await question.load()
        #expect(question.product != nil)
        #expect(question.failure == nil)
    }

    @Test func kitchenCannotCorrectTheCount() async throws {
        let (_, question) = try await refused(role: "KITCHEN")
        question.counted = "1"
        #expect(!question.canSave)
        await question.save(reason: "Ajuste")
        #expect(adjustments.isEmpty)
    }
}
