import Foundation
import StokyAPI
import Testing
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `src/__tests__/components/ReceiptReviewFlow.test.tsx`, what of it is not
/// drawing, and the receipt itself.
struct ReceiptsReviewRulesTests {
    let spain = Locale(identifier: "es_ES")
    /// Mercadona, 5.35: "Leche ent" waiting (2 for 1.95), "Garbanzos" recognised,
    /// and two that somebody dealt with.
    var receipt: ReceiptWithItems

    init() throws { receipt = try captured(Procedures.Receipt.getReceiptWithItems) }

    private func text(_ key: String, _ arguments: MessageFormat.Arguments) -> String { ReceiptsStatusTests.key(key, arguments) }

    private func with(_ change: (inout ReceiptWithItems) -> Void) -> ReceiptWithItems {
        var receipt = receipt
        change(&receipt)
        return receipt
    }

    @Test func onlyAPersonsDecisionIsAReview() {
        #expect([MatchStatus.pending, .autoMatched, .userConfirmed, .userCreated, .skipped].map(\.isReviewed)
            == [false, false, true, true, true])
        #expect(receipt.pendingItems == 2)
        #expect(receipt.progress(text) == "receipts.pendingItems count=2")
    }

    @Test func itFinishesOnlyWithNothingLeftToDecide() {
        #expect(!receipt.canFinish)
        let reviewed = with { for i in $0.items.indices { $0.items[i].matchStatus = .userConfirmed } }
        #expect(reviewed.canFinish)
        #expect(reviewed.progress(text) == "receipts.allReviewed")
        // Confirmed whatever its lines say: applying is what is left.
        #expect(with { $0.status = .confirmed }.canFinish)
    }

    @Test func aFailedOneWithoutLinesHasNothingToFinish() {
        let failed = with { $0.status = .failed; $0.items = [] }
        #expect(!failed.canFinish)
        #expect(failed.progress(text) == "receipts.line.failedIntro")
    }

    @Test func aLineWithAProductIsMatchedAndAnyOtherIsLeftOut() {
        let two = with { $0.items = [$0.items[1], $0.items[0]] }
        #expect(two.decisions.map(\.action) == [.match(productId: receipt.items[1].matchedProductId!), .skip])
    }

    // The count of articles the ticket prints.

    private func warning(printed: Int?, quantities: [Double?]) -> String? {
        with { receipt in
            receipt.printedArticles = printed
            receipt.items = quantities.map { var item = receipt.items[0]; item.parsedQuantity = $0; return item }
        }.countWarning(text)
    }

    @Test func itWarnsWhenWhatWasReadDoesNotAddUp() {
        #expect(warning(printed: 3, quantities: [1]) == "receipts.countOff printed=3 read=1")
    }

    @Test func fourOfOneAreFourAndAWeighedOneIsOne() {
        #expect(warning(printed: 5, quantities: [4, 1.886]) == nil)
        #expect(warning(printed: 2, quantities: [nil, nil]) == nil)
    }

    @Test func aCountOfLinesIsAcceptedToo() { #expect(warning(printed: 2, quantities: [4, 1]) == nil) }
    @Test func noCountNoWarning() { #expect(warning(printed: nil, quantities: [4]) == nil) }

    @Test func theIntroSaysWhatThereIs() {
        #expect(receipt.intro(text, locale: spain).hasPrefix("Mercadona • 1 de abril de 2026 • 5,35"))
        #expect(with { $0.store = nil; $0.purchaseDate = nil; $0.totalAmount = nil }.intro(text) == "receipts.storeUnknown")
    }

    @Test func theDayInTheIntroIsTheOneOnThePaper() {
        let open = with { $0.purchaseDate = Date(timeIntervalSince1970: 1_775_001_600) }
        #expect(open.intro(text, locale: spain, timeZone: TimeZone(identifier: "America/New_York")!).contains("1 de abril de 2026"))
    }

    @Test func aLineSaysItsPriceAndHowManyWhenThereAreMore() throws {
        #expect(try #require(receipt.items[0].priceText(locale: spain)).hasSuffix("€ × 2"))
        #expect(try #require(receipt.items[1].priceText(locale: spain)).hasSuffix("€"))
        #expect(receipt.items[1].recognised == "Garbanzos")
        #expect(receipt.items[0].recognised == nil)
    }

    // What is typed.

    private func line(_ name: String, _ price: String, _ quantity: String) -> ReceiptsLineDraft.Line? {
        var draft = ReceiptsLineDraft()
        (draft.name, draft.price, draft.quantity) = (name, price, quantity)
        return draft.line
    }

    @Test func aLineIsReadAsTyped() {
        #expect(line(" Huevos L ", "2,95", "1") == .init(name: "Huevos L", price: 2.95, quantity: 1))
        #expect(line("Huevos", " ", "1.5") == .init(name: "Huevos", price: nil, quantity: 1.5))
    }

    @Test func whatTheServerWouldRefuseIsNotSent() {
        #expect(line("  ", "1", "1") == nil)
        #expect(line("Huevos", "0", "1") == nil)
        #expect(line("Huevos", "0,004", "1") == nil)
        #expect(line("Huevos", "dos", "1") == nil)
        #expect(line("Huevos", "1", "0") == nil)
        #expect(line("Huevos", "1", "") == nil)
        #expect(line("Huevos", "1", "inf") == nil)
        #expect(line("Huevos", "nan", "1") == nil)
        #expect(line(String(repeating: "a", count: 201), "1", "1") == nil)
    }

    @Test func theDetailsReplaceWhatIsThere() throws {
        var draft = ReceiptsDetailsDraft(receipt)
        #expect(draft.total == "5.35")
        let input = try #require(draft.input("r1", storeId: "s1", storeName: nil))
        // Its midnight, as the parser keeps a printed date.
        #expect(input.purchaseDate == Date(timeIntervalSince1970: 1_775_001_600))
        #expect(input.totalAmount == 5.35)
        draft.date = nil
        draft.total = " "
        let empty = try #require(draft.input("r1", storeId: nil, storeName: nil))
        #expect(empty.purchaseDate == nil && empty.totalAmount == nil && empty.storeId == nil)
        draft.total = "-3"
        #expect(!draft.isValid)
        #expect(draft.input("r1", storeId: nil, storeName: nil) == nil)
    }

    /// Half past midnight in Madrid is still yesterday in UTC.
    @Test func todayIsThePersonsDay() {
        let now = Date(timeIntervalSince1970: 1_775_001_600 - 90 * 60)
        #expect(ReceiptsDetailsDraft.today(now, in: TimeZone(identifier: "Europe/Madrid")!) == Date(timeIntervalSince1970: 1_775_001_600))
    }

    // One line's card.

    @Test func aScannedProductJoinsTheSuggestionsChosen() {
        var card = ReceiptsCard()
        #expect(card.selected(for: receipt.items[0]) == nil)
        card.found("p9", named: "Leche desnatada")
        #expect(card.choices(for: receipt.items[0]).map(\.name) == ["Leche desnatada", "Leche entera"])
        #expect(card.selected(for: receipt.items[0]) == "p9")
        // One that was suggested already is not there twice.
        card.found(receipt.items[0].candidates![0].productId, named: "Leche entera")
        #expect(card.choices(for: receipt.items[0]).count == 1)
    }

    @Test func anotherNameForgetsWhatWasPickedFromTheOldOne() {
        var card = ReceiptsCard()
        card.choose("p9")
        card.corrected(from: "Leche ent", to: "Leche ent")
        #expect(card.selected(for: receipt.items[0]) == "p9")
        card.corrected(from: "Leche ent", to: "Leche")
        #expect(card.selected(for: receipt.items[0]) == nil)
        #expect(card.selected(for: receipt.items[1]) == receipt.items[1].matchedProductId)
    }
}

@MainActor
struct ReceiptsReviewFlowTests {
    let phone = SignInPhone()

    /// The review with its receipt on screen.
    private func open(_ status: String = "NEEDS_REVIEW", reviewed: Bool = false) async throws -> (ReceiptsReview, AccountSession) {
        let session = try await phone.session()
        try serve(status, reviewed: reviewed)
        let review = ReceiptsReview(receiptId: "r1", reading: ReceiptsReading(receiptId: "r1") { _ in })
        await review.receipt.load(from: session.reads)
        return (review, session)
    }

    private func serve(_ status: String, reviewed: Bool = false) throws {
        var body = String(decoding: try contract("receipt.getReceiptWithItems"), as: UTF8.self)
            .replacingOccurrences(of: "NEEDS_REVIEW", with: status)
        if reviewed {
            body = body.replacingOccurrences(of: "PENDING", with: "SKIPPED").replacingOccurrences(of: "AUTO_MATCHED", with: "USER_CONFIRMED")
        }
        phone.server.answers["receipt.getReceiptWithItems"] = .init(body: body)
    }

    private func input(_ procedure: String) throws -> JSONValue? {
        try phone.server.calls(to: procedure).last?.httpBody.map { try JSONValue.parse($0) }?["json"]
    }

    private func calls(_ procedure: String) -> Int { phone.server.calls(to: procedure).count }

    @Test func oneTapConfirmsAndAppliesInThatOrder() async throws {
        let (review, session) = try await open(reviewed: true)
        #expect(await review.finish(in: session))
        let writes = phone.server.requests.filter { $0.httpMethod == "POST" }.map { $0.url!.lastPathComponent }
        #expect(writes.suffix(2) == ["receipt.confirmAll", "receipt.applyReceipt"])
    }

    @Test func aConfirmedOneIsOnlyApplied() async throws {
        let (review, session) = try await open("CONFIRMED")
        #expect(await review.finish(in: session))
        #expect(calls("receipt.confirmAll") == 0)
        #expect(calls("receipt.applyReceipt") == 1)
    }

    @Test func whatCouldNotBeConfirmedIsNotApplied() async throws {
        for (answer, phrase) in [(ScriptedServer.Answer.refusal(400), Phrase.web("receipts.confirmAllFailed")),
                                 (.offline, .writeNotSent), (.init(failure: .timedOut), .writeUnknown)] {
            let (review, session) = try await open(reviewed: true)
            phone.server.answers["receipt.confirmAll"] = answer
            #expect(await !review.finish(in: session))
            #expect(calls("receipt.applyReceipt") == 0)
            #expect(session.notices.visible.map(\.phrase) == [phrase])
        }
    }

    /// Then only applying is left, and the next tap does only that.
    @Test func aRefusedApplicationIsSaidAndShowsWhatIsTrue() async throws {
        let (review, session) = try await open(reviewed: true)
        try serve("CONFIRMED")
        phone.server.answers["receipt.applyReceipt"] = .refusal(400)
        #expect(await !review.finish(in: session))
        #expect(session.notices.visible.map(\.phrase) == [.web("receipts.applyFailed")])
        #expect(review.receipt.value?.status == .confirmed)
        phone.server.answers["receipt.applyReceipt"] = nil
        #expect(await review.finish(in: session))
        #expect(calls("receipt.confirmAll") == 1)
    }

    @Test func nothingIsFinishedWhileALineWaits() async throws {
        let (review, session) = try await open()
        #expect(await !review.finish(in: session))
        #expect(calls("receipt.confirmAll") == 0)
    }

    @Test func aDecisionIsSentOnceAndShownBeforeItsButtonsReturn() async throws {
        let (review, session) = try await open()
        let item = try #require(review.receipt.value?.items.first)
        try serve("NEEDS_REVIEW", reviewed: true)
        async let first: Void = review.decide(item, .match(productId: "p9"), in: session)
        async let second: Void = review.decide(item, .match(productId: "p9"), in: session)
        _ = await (first, second)
        #expect(calls("receipt.confirmItem") == 1)
        #expect(try input("receipt.confirmItem")?["action"]?.stringValue == "MATCH")
        #expect(review.receipt.value?.canFinish == true)
        #expect(review.sending.isEmpty)
    }

    @Test func aRefusedDecisionLeavesTheFormAsItWas() async throws {
        let (review, session) = try await open()
        let item = try #require(review.receipt.value?.items.first)
        phone.server.answers["receipt.confirmItem"] = .refusal(500)
        review[card: item.id].create()
        await review.decide(item, .create(customName: "Leche"), in: session)
        #expect(review[card: item.id].step == .creating)
        #expect(session.notices.visible.map(\.phrase) == [.web("receipts.confirmItemFailed")])
        phone.server.answers["receipt.confirmItem"] = nil
        await review.decide(item, .create(customName: "Leche"), in: session)
        #expect(review[card: item.id].step == .deciding)
    }

    @Test func aCorrectionStartsFromWhatWasReadAndReplacesIt() async throws {
        let (review, session) = try await open()
        let item = try #require(review.receipt.value?.items.first)
        review[card: item.id].correct(item)
        #expect(review[card: item.id].draft.name == "Leche ent")
        #expect(review[card: item.id].draft.price == "1.95")
        #expect(review[card: item.id].draft.quantity == "2")
        review[card: item.id].draft.price = ""
        await review.correct(item, in: session)
        let input = try input("receipt.updateItem")
        #expect(input?["name"]?.stringValue == "Leche ent")
        #expect(input?["price"] == nil)
        #expect(input?["quantity"]?.numberValue == 2)
        #expect(review[card: item.id].step == .deciding)
    }

    @Test func aRemovedLineIsPutBackAsItRead() async throws {
        let (review, session) = try await open()
        let item = try #require(review.receipt.value?.items.first)
        await review.remove(item, in: session)
        #expect(try input("receipt.removeItem")?["receiptItemId"]?.stringValue == item.id)
        let notice = try #require(session.notices.visible.first)
        #expect(notice.phrase == .web("receipts.line.removed"))
        session.notices.undo(notice.id)
        await settle()
        let input = try input("receipt.addItem")
        #expect(input?["receiptId"]?.stringValue == "r1")
        #expect(input?["name"]?.stringValue == "Leche ent")
        #expect(input?["price"]?.numberValue == 1.95)
        #expect(input?["quantity"]?.numberValue == 2)
    }

    @Test func aRefusedRemovalOffersNoUndo() async throws {
        let (review, session) = try await open()
        phone.server.answers["receipt.removeItem"] = .refusal(400)
        await review.remove(try #require(review.receipt.value?.items.first), in: session)
        #expect(session.notices.visible.map(\.phrase) == [.web("receipts.line.removeFailed")])
        #expect(session.notices.visible.first?.canUndo == false)
    }

    @Test func aLineIsAddedAndItsFormCloses() async throws {
        let (review, session) = try await open("FAILED")
        review.newLine = ReceiptsLineDraft()
        await review.addLine(in: session)
        #expect(calls("receipt.addItem") == 0)
        review.newLine?.name = "Huevos L"
        review.newLine?.price = "2,95"
        await review.addLine(in: session)
        #expect(try input("receipt.addItem")?["price"]?.numberValue == 2.95)
        #expect(review.newLine == nil)
    }

    @Test func theDetailsAreSentWithTheirEmptyFields() async throws {
        let (review, session) = try await open()
        review.editDetails()
        review.details?.date = nil
        review.details?.total = ""
        await review.saveDetails(storeId: nil, storeName: "Frutería Paqui", in: session)
        let input = try input("receipt.updateDetails")
        #expect(input?["purchaseDate"] == .null)
        #expect(input?["totalAmount"] == .null)
        #expect(input?["storeName"]?.stringValue == "Frutería Paqui")
        #expect(review.details == nil)
    }

    @Test func itsLinesAppearWhenTheReadingEnds() async throws {
        let (review, session) = try await open("PROCESSING")
        #expect(review.isBeingRead)
        try serve("NEEDS_REVIEW")
        phone.server.answers["receipt.getStatus"] = .init(body: String(decoding: try contract("receipt.getStatus"), as: UTF8.self))
        await review.followReading(in: session)
        #expect(!review.isBeingRead)
        #expect(review.receipt.value?.status == .needsReview)
        // And then it is not asked again.
        await review.followReading(in: session)
        #expect(calls("receipt.getStatus") == 1)
    }
}
