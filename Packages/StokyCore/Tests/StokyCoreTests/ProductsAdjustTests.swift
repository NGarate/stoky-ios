import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ports `AdjustStockPage.test.tsx`.
@MainActor
struct ProductsAdjustTests {
    let phone = SignInPhone()
    /// 3.5 l.
    let milk: Product

    init() throws { milk = try captured(Procedures.Product.getById) }

    private func sent() throws -> JSONValue? {
        try phone.server.calls(to: "adjustStock").last?.httpBody.map { try JSONValue.parse($0) }?["json"]
    }

    @Test func theCountIsSentAsTheDifferenceEitherWay() async throws {
        let session = try await phone.session()
        for (actual, difference) in [("1,2", -2.3), ("5", 1.5), ("0", -3.5)] {
            let adjustment = StockAdjustment()
            adjustment.actual = actual
            adjustment.reason = " Recuento "
            #expect(await adjustment.save(milk, in: session))
            #expect(try sent() == ["productId": .string(milk.id), "quantity": .number(difference), "unit": "l",
                                   "reason": "Recuento", "expectedStock": 3.5])
        }
        #expect(session.notices.visible.map(\.phrase)
            == [.web("products.adjust.saved", ["name": "Leche entera", "stock": 0, "unit": "l"])])
        #expect(session.queue.state.pending.isEmpty)
    }

    @Test func aBlankIsNotAZeroAndNothingIsNotAnAdjustment() async throws {
        let session = try await phone.session()
        let adjustment = StockAdjustment()
        #expect(await adjustment.save(milk, in: session) == false)
        #expect(adjustment.messages == [.web("products.adjust.errorActualInvalid"), .web("products.adjust.errorReasonRequired")])
        adjustment.actual = "3.5"
        adjustment.reason = "Recuento"
        #expect(await adjustment.save(milk, in: session) == false)
        #expect(adjustment.messages == [.web("products.adjust.errorSame")])
        // Less than the server keeps is nothing too.
        adjustment.actual = "3.5004"
        #expect(await adjustment.save(milk, in: session) == false)
        #expect(adjustment.refusals == 3)
        #expect(phone.server.calls(to: "adjustStock").isEmpty)
    }

    @Test func aRefusalAsksAgainForTheStockAndNothingIsSentTwice() async throws {
        let session = try await phone.session()
        let adjustment = StockAdjustment()
        adjustment.actual = "1"
        adjustment.reason = "Recuento"
        let answers: [(ScriptedServer.Answer, Phrase)] = [
            (.refusal(409, "Stock changed; refresh before adjusting"), .web("products.adjust.errorStockChanged")),
            (.refusal(409, "Adjustment would take stock below zero"), .web("products.adjust.errorGeneric")),
            (.refusal(404, "Product not found"), .web("products.adjust.errorNotFound")),
            (.refusal(403, "No household"), .web("products.adjust.errorNoHousehold")),
            (.offline, .writeNotSent),
            (.init(failure: .timedOut), .writeUnknown),
        ]
        for (index, (answer, phrase)) in answers.enumerated() {
            phone.server.answers["inventory.adjustStock"] = answer
            let revision = session.reads.revision
            #expect(await adjustment.save(milk, in: session) == false)
            #expect(adjustment.messages == [phrase])
            #expect(session.reads.revision == revision + 1)
            #expect(phone.server.calls(to: "adjustStock").count == index + 1)
            if !phrase.isAppOnly { #expect(try catalogue(has: phrase.key)) }
        }
        #expect(adjustment.actual == "1")
        #expect(session.notices.visible.isEmpty)
    }
}
