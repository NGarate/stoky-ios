import Foundation
import Testing
import StokyAPI
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
struct LoaderTests {
    let shelf = Shelf()

    // MARK: Drawing at once

    @Test func theFirstLoadGoesFromLoadingToTheAnswer() async {
        let list = productList()
        #expect(list.value == nil && list.phase == .loading && !list.isFetching)
        await list.load(from: shelf.open())
        #expect(list.names == ["Leche"])
        #expect(list.fetchedAt == shelf.clock)
        #expect(!list.isFetching && !list.couldNotRefresh)
    }

    /// "A restored answer is shown, never trusted", even seconds later.
    @Test func whatTheDeviceKeptIsDrawnWhileTheServerIsAsked() async {
        await productList().load(from: shelf.open())
        let before = shelf.clock
        shelf.clock += 5
        let gate = Gate()
        shelf.server.answer = { _ in
            await gate.pass()
            return .products("Pan")
        }

        let list = productList()
        async let loaded: Void = list.load(from: shelf.open())
        await gate.arrival()
        #expect(list.names == ["Leche"])
        #expect(list.fetchedAt == before)
        #expect(list.isFetching && !list.couldNotRefresh)

        gate.open()
        await loaded
        #expect(list.names == ["Pan"])
        #expect(list.fetchedAt == shelf.clock)
    }

    @Test func whatTheDeviceKeptNeverCountsAsFresh() async {
        await productList().load(from: shelf.open())
        let cache = shelf.open()
        shelf.server.answer = { _ in throw offline }
        await productList().load(from: cache)
        shelf.server.answer = { _ in .products("Pan") }
        let list = productList()
        await list.load(from: cache)
        #expect(list.names == ["Pan"])
    }

    @Test func aFreshAnswerIsNotAskedForAgain() async {
        let cache = shelf.open(), list = productList()
        await list.load(from: cache)
        shelf.clock += 29
        await list.load(from: cache)
        let another = productList()
        await another.load(from: cache)
        #expect(another.names == ["Leche"])
        #expect(shelf.server.asked.count == 1)

        shelf.clock += 1
        shelf.server.answer = { _ in .products("Pan") }
        await another.load(from: cache)
        #expect(shelf.server.asked.count == 2)
        // The first one takes it from the cache.
        await list.load(from: cache)
        #expect(list.names == ["Pan"])
        #expect(shelf.server.asked.count == 2)
    }

    @Test func aReadThatIsNotKeptIsRememberedForTheSession() async {
        let cache = shelf.open()
        shelf.server.answer = { _ in .prices("Leche") }
        await Loader(Procedures.Price.getProductPrices, ProductPricesInput()).load(from: cache)
        #expect(shelf.files.isEmpty)
        shelf.server.answer = { _ in throw offline }
        shelf.clock += 60
        let again = Loader(Procedures.Price.getProductPrices, ProductPricesInput())
        await again.load(from: cache)
        #expect(again.names == ["Leche"] && again.couldNotRefresh)
    }

    /// `shopping.getAutoList` answers `null` until there is one.
    @Test func noneIsAnAnswer() async {
        shelf.server.answer = { _ in .json("null") }
        let cache = shelf.open()
        for _ in 0..<2 {
            let list = Loader(Procedures.Shopping.getAutoList)
            await list.load(from: cache)
            #expect(list.value == .some(nil))
        }
        #expect(shelf.server.asked == ["shopping.getAutoList"])
    }

    // MARK: Asking again

    @Test func pullingToRefreshAlwaysAsks() async {
        let list = productList()
        await list.load(from: shelf.open())
        shelf.server.answer = { _ in .products("Pan") }
        await list.refresh()
        #expect(list.names == ["Pan"])
    }

    @Test func fetchesDoNotOverlap() async {
        let gate = Gate(), cache = shelf.open(), list = productList()
        shelf.server.answer = { _ in
            await gate.pass()
            return .products("Pan")
        }
        async let first: Void = list.load(from: cache)
        await gate.arrival()
        async let second: Void = list.load(from: cache)
        async let third: Void = list.refresh()
        await Task.yield()
        gate.open()
        _ = await (first, second, third)
        #expect(shelf.server.asked.count == 1)
    }

    @Test func theTriggerMovesWithTheInputTheServerAndTheApp() async {
        let cache = shelf.open(), list = productList()
        var seen = [list.trigger(cache)]
        list.input.search = "pan"
        seen.append(list.trigger(cache))
        cache.serverChanged()
        seen.append(list.trigger(cache))
        cache.recheck()
        seen.append(list.trigger(cache))
        #expect(Set(seen).count == 4)
        await list.load(from: cache)
        #expect(list.trigger(cache) == seen.last, "loading must not start itself again")
    }

    @Test func whatTheQueueSentMakesEverythingStaleAndWakingDoesNot() async {
        let cache = shelf.open(), list = productList()
        await list.load(from: cache)
        cache.recheck()
        await list.load(from: cache)
        #expect(shelf.server.asked.count == 1)
        cache.serverChanged()
        await list.load(from: cache)
        #expect(shelf.server.asked.count == 2)
    }

    /// The answer may be from before the change: drawn, the tick comes undone.
    @Test(.timeLimit(.minutes(1))) func anAnswerAskedForBeforeTheServerChangedIsDropped() async {
        let gate = Gate(), cache = shelf.open(), list = productList()
        shelf.server.answer = { [shelf] _ in
            guard shelf.server.asked.count == 1 else { return .products("después") }
            await gate.pass()
            return .products("antes")
        }
        async let first: Void = list.load(from: cache)
        await gate.arrival()
        cache.serverChanged()
        await list.load(from: cache)
        #expect(list.names == ["después"])
        gate.open()
        await first
        #expect(list.names == ["después"])
        #expect(cache.entry(ProductListInput().key, as: ProductPage.self)?.value.products.first?.name == "después")
        #expect(shelf.reported.isEmpty)
    }

    // MARK: Failing

    @Test func withoutASignalAndNothingKeptItSaysSoAtOnce() async {
        shelf.server.answer = { _ in throw offline }
        let list = productList()
        await list.load(from: shelf.open())
        #expect(list.value == nil && list.phase == .nothingSaved && !list.couldNotRefresh)
        #expect(shelf.server.asked.count == 1)
    }

    struct Refusal: Sendable {
        var answer: FakeServer.Answer
        var phase: LoadPhase
        var asked: Int
    }

    @Test(arguments: [
        Refusal(answer: .refusal(500), phase: .failed, asked: 3),
        Refusal(answer: .refusal(403), phase: .failed, asked: 1),
        Refusal(answer: .refusal(429), phase: .failed, asked: 1),
        Refusal(answer: .json(#"{"products":7}"#), phase: .failed, asked: 1),
        Refusal(answer: .portal, phase: .nothingSaved, asked: 3),
    ])
    func whatFailedIsToldApartAndOnlyBadLuckIsTriedAgain(refusal: Refusal) async {
        shelf.server.answer = { _ in refusal.answer }
        let list = productList()
        await list.load(from: shelf.open())
        #expect(list.phase == refusal.phase)
        #expect(shelf.server.asked.count == refusal.asked)
        #expect(shelf.pauses == (refusal.asked == 3 ? [1, 2] : []))
        #expect(shelf.reported.count == 1)
        #expect(shelf.files.isEmpty)
    }

    @Test func aDroppedConnectionIsTriedAgain() async {
        shelf.server.answer = { [shelf] _ in
            if shelf.server.asked.count == 1 { throw URLError(.networkConnectionLost) }
            return .products("Leche")
        }
        let list = productList()
        await list.load(from: shelf.open())
        #expect(list.names == ["Leche"] && shelf.reported.isEmpty)
    }

    @Test func tryingAgainShowsLoadingAndThenTheAnswer() async {
        shelf.server.answer = { _ in .refusal(403) }
        let list = productList()
        await list.load(from: shelf.open())
        let gate = Gate()
        shelf.server.answer = { _ in
            await gate.pass()
            return .products("Leche")
        }
        async let retried: Void = list.refresh()
        await gate.arrival()
        #expect(list.phase == .loading)
        gate.open()
        await retried
        #expect(list.names == ["Leche"])
    }

    @Test func aFailedRefreshKeepsWhatIsOnScreenAndSaysItIsOld() async {
        let cache = shelf.open(), list = productList()
        await list.load(from: cache)
        let seen = shelf.clock
        shelf.clock += 10
        shelf.server.answer = { _ in .refusal(401) }
        await list.refresh()
        #expect(list.names == ["Leche"] && list.couldNotRefresh)
        #expect(list.fetchedAt == seen)
        #expect(shelf.reported.map { Classify.outcome(of: $0, path: "product.list") } == [.auth])

        // Waking asks again, however fresh what is on screen was.
        shelf.server.answer = { _ in .products("Pan") }
        cache.recheck()
        await list.load(from: cache)
        #expect(list.names == ["Pan"] && !list.couldNotRefresh)
    }

    @Test func whatIsGoneIsNotAFailureToTryAgain() async {
        shelf.server.answer = { _ in .notFound }
        let list = Loader(Procedures.Shopping.getById, ByID(id: "x"))
        await list.load(from: shelf.open())
        #expect(list.isNotFound && list.phase == .failed)
    }

    @Test func aKeptAnswerOfAnotherShapeIsAskedForInstead() async throws {
        let read = StoredRead(key: ProductListInput().key, fetchedAt: shelf.clock, payload: ["products": 7])
        try AccountDirectory.write(JSONEncoder().encode(read), to: ReadFiles.file(for: read.key, in: shelf.reads))
        let list = productList()
        await list.load(from: shelf.open())
        #expect(list.names == ["Leche"])
    }

    // MARK: Another question

    @Test func aLateAnswerToThePageBeforeIsDropped() async {
        let gate = Gate(), cache = shelf.open(), list = productList("a")
        shelf.server.answer = { question in
            if question.contains(#""a""#) {
                await gate.pass()
                return .products("A")
            }
            return .products("B")
        }
        async let first: Void = list.load(from: cache)
        await gate.arrival()
        list.input.search = "b"
        #expect(list.value == nil && list.phase == .loading)
        await list.load(from: cache)
        gate.open()
        await first
        #expect(list.names == ["B"])
    }

    @Test func goingBackAPageDrawsItAtOnce() async {
        let cache = shelf.open(), list = productList("a")
        await list.load(from: cache)
        shelf.server.answer = { _ in .products("B") }
        list.input.search = "b"
        #expect(list.value == nil && list.fetchedAt == nil)
        await list.load(from: cache)
        list.input.search = "a"
        #expect(list.names == ["Leche"])
        list.input = list.input
        #expect(list.names == ["Leche"], "the same question is not another")
    }

    @Test func aSearchThatAsksAsItIsTypedKeepsTheLastAnswer() async {
        let cache = shelf.open()
        let list = Loader(Procedures.Product.list, ProductListInput(search: "a"), keepsPrevious: true)
        await list.load(from: cache)
        list.input.search = "b"
        #expect(list.names == ["Leche"])
        shelf.server.answer = { _ in .products("B") }
        await list.load(from: cache)
        #expect(list.names == ["B"])

        list.input.search = "c"
        shelf.server.answer = { _ in throw offline }
        await list.load(from: cache)
        #expect(list.value == nil && list.phase == .nothingSaved, "the answer to b is not one to c")
    }

    // MARK: More pages

    func history() -> Loader<StockHistoryInput, StockHistoryPage> {
        Loader(Procedures.Inventory.getStockHistory, StockHistoryInput(productId: "p", limit: 2), paging: .stockHistory)
    }

    @Test func morePagesAreAddedAndRefreshedTogether() async {
        shelf.server.answer = { $0.contains("cursor") ? .history("c", next: "c") : .history("a", "b", next: "b") }
        let list = history(), cache = shelf.open()
        await list.load(from: cache)
        #expect(list.hasMore)
        async let tap: Void = list.loadMore()
        async let again: Void = list.loadMore()
        _ = await (tap, again)
        #expect(list.value?.entries.map(\.id) == ["a", "b", "c"], "two taps are one page")
        #expect(shelf.server.asked.last == #"inventory.getStockHistory {"cursor":"b","limit":2,"productId":"p"}"#)
        #expect(shelf.server.asked.count == 2)

        shelf.server.answer = { $0.contains("cursor") ? .history("b") : .history("new", "a", next: "a") }
        cache.serverChanged()
        await list.load(from: cache)
        #expect(list.value?.entries.map(\.id) == ["new", "a", "b"])
        #expect(!list.hasMore)
    }

    @Test func aPageThatFailsLeavesTheOnesThereWere() async {
        shelf.server.answer = { $0.contains("cursor") ? .refusal(403) : .history("a", next: "a") }
        let list = history()
        await list.load(from: shelf.open())
        await list.loadMore()
        #expect(list.value?.entries.map(\.id) == ["a"])
        #expect(list.hasMore && list.couldNotRefresh && !list.isLoadingMore)
        shelf.server.answer = { $0.contains("cursor") ? .history("b", next: "b") : .history("a", next: "a") }
        await list.refresh()
        #expect(list.value?.entries.map(\.id) == ["a"])
        await list.loadMore()
        #expect(list.value?.entries.map(\.id) == ["a", "b"])
        #expect(!list.couldNotRefresh)
    }

    @Test func aRefreshDuringAnotherPageBringsBoth() async {
        shelf.server.answer = { _ in .history("a", next: "a") }
        let list = history(), cache = shelf.open(), gate = Gate()
        await list.load(from: cache)
        shelf.server.answer = { [shelf] in
            if shelf.server.asked.count == 2 { await gate.pass() }
            return $0.contains("cursor") ? .history("b") : .history("a", next: "a")
        }
        async let more: Void = list.loadMore()
        await gate.arrival()
        #expect(list.isLoadingMore)
        await list.refresh()
        gate.open()
        await more
        #expect(list.value?.entries.map(\.id) == ["a", "b"])
    }

    @Test func receiptsGoOnFromTheLastOne() async throws {
        let (page, rest) = try (contract("receipt.list.page"), contract("receipt.list"))
        shelf.server.answer = { .init(body: String(decoding: $0.contains("cursor") ? rest : page, as: UTF8.self)) }
        let list = Loader(Procedures.Receipt.list, ReceiptListInput(limit: 50), paging: .receipts)
        await list.load(from: shelf.open())
        let next = try #require(list.value?.nextCursor)
        #expect(list.hasMore)
        await list.loadMore()
        #expect(shelf.server.asked.last == #"receipt.list {"cursor":"\#(next)","limit":50}"#)
        #expect(list.value?.items.count == 4)
        #expect(!list.hasMore)
    }
}

extension ProductListInput {
    var key: String { try! Procedures.Product.list.cacheKey(self) }
}
