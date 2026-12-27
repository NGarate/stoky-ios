import Foundation
import Testing
import StokyAPI
@testable import StokyCore

@MainActor
struct ReadCacheTests {
    let shelf = Shelf()

    /// What a new launch without a signal shows.
    func reopened(user: String = "cuser1", _ search: String? = nil) async -> [String]? {
        shelf.server.answer = { _ in throw offline }
        let list = productList(search)
        await list.load(from: shelf.open(user: user))
        return list.names
    }

    func keep(_ search: String? = nil, user: String = "cuser1") async {
        await productList(search).load(from: shelf.open(user: user))
    }

    func file() throws -> URL { try #require(shelf.files.first) }

    @Test func theSevenReadsOfTheWebAreKept() {
        #expect(ReadCache.persisted == [
            "shopping.getBuyList", "shopping.getById", "shopping.list", "inventory.getStockOverview",
            "inventory.getExpiringItems", "inventory.getExpiredItems", "product.list",
        ])
    }

    @Test func eachQuestionHasAFileOfItsOwn() async throws {
        await keep()
        await keep("leche")
        #expect(shelf.files.count == 2)
        #expect(await reopened("leche") == ["Leche"])
        #expect(await reopened("pan") == nil)
        let stored = try JSONDecoder().decode(StoredRead.self, from: Data(contentsOf: file()))
        #expect(stored.v == 1 && stored.fetchedAt == shelf.clock)
    }

    @Test func aDayLaterItIsNotShown() async {
        await keep()
        shelf.clock += day
        #expect(await reopened() == ["Leche"])
        shelf.clock += 1
        #expect(await reopened() == nil)
        #expect(shelf.files.isEmpty)
    }

    @Test func aClockSetBackDoesNotMakeItEternal() async {
        await keep()
        shelf.clock -= day + 1
        #expect(await reopened() == nil)
    }

    @Test(arguments: ["", "{", "[]", "{}"])
    func whatCannotBeReadIsRemovedAndAskedFor(text: String) async throws {
        await keep()
        let file = try file()
        try Data(text.utf8).write(to: file)
        #expect(await reopened() == nil)
        #expect(shelf.files.isEmpty)
    }

    @Test func aFileOfAnotherVersionIsNotRead() async throws {
        await keep()
        var stored = try JSONDecoder().decode(StoredRead.self, from: Data(contentsOf: file()))
        stored.v = 2
        try JSONEncoder().encode(stored).write(to: file())
        #expect(await reopened() == nil)
    }

    /// As when two keys have one hash.
    @Test func anotherQuestionsAnswerIsNeverServed() async throws {
        await keep("leche")
        let other = ReadFiles.file(for: ProductListInput(search: "pan").key, in: shelf.reads)
        try FileManager.default.copyItem(at: file(), to: other)
        #expect(await reopened("pan") == nil)
        #expect(await reopened("leche") == ["Leche"])
    }

    @Test func accountsDoNotSeeEachOthers() async {
        await keep()
        #expect(await reopened(user: "cuser2") == nil)
        #expect(await reopened() == ["Leche"])
    }

    @Test func aFileNameHoldsAnySearch() {
        let key = ProductListInput(search: String(repeating: "ñ/../", count: 500)).key
        let name = ReadFiles.file(for: key, in: shelf.reads).lastPathComponent
        #expect(name.wholeMatch(of: /product\.list-[0-9a-f]{1,16}\.json/) != nil)
        // The same at every launch, unlike `Hasher`; FNV-1a's own test vector.
        #expect(ReadFiles.file(for: "foobar", in: shelf.reads).lastPathComponent == "foobar-85944171f73967e8.json")
    }

    @Test func signingOutLeavesNothingAndNothingComesBack() async {
        let gate = Gate(), cache = shelf.open(), list = productList("tarde")
        await productList().load(from: cache)
        shelf.server.answer = { _ in
            await gate.pass()
            return .products("Pan")
        }
        async let late: Void = list.load(from: cache)
        await gate.arrival()
        await cache.purge()
        gate.open()
        await late
        #expect(!FileManager.default.fileExists(atPath: shelf.reads.path))
        #expect(cache.entry(ProductListInput().key, as: ProductPage.self) == nil)
    }

    @Test func oldAnswersNobodyAsksForAreSweptAway() async throws {
        await keep("vieja")
        try FileManager.default.setAttributes([.modificationDate: Date() - day - 60], ofItemAtPath: file().path)
        await keep("nueva")
        #expect(shelf.files.count == 1)
        #expect(await reopened("nueva") == ["Leche"])
    }

    @Test func aDiskThatRefusesOnlyLosesTheCopy() async throws {
        try FileManager.default.createDirectory(at: shelf.reads.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: shelf.reads)
        let list = productList()
        await list.load(from: shelf.open())
        #expect(list.names == ["Leche"] && !list.couldNotRefresh)
    }

    /// Dates and decimals, as the server sent them, through the disk.
    @Test func aCapturedAnswerComesBackWhole() async throws {
        let body = String(decoding: try contract("inventory.getExpiringItems"), as: UTF8.self)
        shelf.server.answer = { _ in FakeServer.Answer(body: body) }
        let first = Loader(Procedures.Inventory.getExpiringItems, ExpiringInput())
        await first.load(from: shelf.open())
        let batches = try #require(first.value)
        #expect(!batches.isEmpty)

        shelf.server.answer = { _ in throw offline }
        let again = Loader(Procedures.Inventory.getExpiringItems, ExpiringInput())
        await again.load(from: shelf.open())
        #expect(again.value == batches)
    }
}
