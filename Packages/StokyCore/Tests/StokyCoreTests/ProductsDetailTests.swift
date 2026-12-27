import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ports `ProductDetailStepper.test.tsx` and `ProductDetailDelete.test.tsx`.
@MainActor
struct ProductsDetailTests {
    let phone = SignInPhone()
    /// Leche entera, 3.5 l of a minimum of 2.5: 1 and 1.5 in the Nevera, 1 nowhere.
    let milk: Product

    init() throws { milk = try captured(Procedures.Product.getById) }

    private func shown(_ session: AccountSession) -> ProductDetail {
        ProductDetail(milk, pending: session.queue.state.pending)
    }

    @Test func eachPressIsAQueuedOneInItsUnitWithAnUndo() async throws {
        let session = try await phone.session()
        session.step(milk, by: .add)
        session.step(milk, by: .add)
        session.step(milk, by: .remove)
        let pending = session.queue.state.pending
        #expect(pending.map(\.path) == ["inventory.addStock", "inventory.addStock", "inventory.consumeStock"])
        #expect(pending.map(\.labelKey) == ["offline.addedStock", "offline.addedStock", "offline.usedUp"])
        // Nothing invented: no place, no date.
        #expect(pending.allSatisfy {
            $0.input == ["productId": .string(milk.id), "quantity": 1, "unit": "l"]
        })
        #expect(shown(session).total == 4.5)

        await settle()
        #expect(phone.server.changes.isEmpty)
        #expect(session.notices.visible.count == 3)
        session.notices.undo(try #require(session.notices.visible.last).id)
        #expect(shown(session).total == 5.5)
    }

    @Test func theStateFollowsWhatIsNotSentYet() async throws {
        let session = try await phone.session()
        #expect(shown(session).state == .ok)
        session.step(milk, by: .remove)
        #expect(shown(session).state == .ok)
        session.step(milk, by: .remove)
        #expect(shown(session).state == .low)
        session.step(milk, by: .remove)
        session.step(milk, by: .remove)
        #expect(shown(session).total == -0.5)
        #expect(shown(session).state == .empty)
    }

    @Test func aShelfAddsUpWhatIsLeftOfItsBatches() {
        let detail = ProductDetail(milk, pending: [])
        #expect(detail.shelves.map(\.name) == ["Nevera", nil])
        #expect(detail.shelves.map(\.quantity) == [2.5, 1])
    }

    @Test func theBatchesAreTheOnesWithADateAndSomethingLeftSoonestFirst() {
        var product = milk
        #expect(ProductDetail(product, pending: []).batches.map(\.quantity) == [1, 2, 1])
        #expect(ProductDetail(product, pending: []).batches.map(\.remaining) == [1, 1.5, 1])
        product.stockEntries![0].remaining = 0
        #expect(ProductDetail(product, pending: []).batches.map(\.remaining) == [1.5, 1])
        #expect(ProductDetail(product, pending: []).shelves.map(\.quantity) == [1.5, 1])
    }

    @Test func aProductThatWasUsedIsNotOfferedForDeletion() {
        var product = milk
        #expect(ProductDetail(product, pending: []).hasStockHistory)
        product.stockEntries = []
        #expect(!ProductDetail(product, pending: []).hasStockHistory)
    }

    @Test func aDeletionIsSaidAndARefusalExplained() async throws {
        let session = try await phone.session(role: "ADMIN")
        phone.server.answers["product.delete"] = .refusal(409, "This product still has 2 price records. Remove those first.")
        #expect(await session.delete(milk) == .web("products.detail.deleteConflict"))
        phone.server.answers["product.delete"] = .refusal(404, "Product not found")
        #expect(await session.delete(milk) == .web("products.detail.deleteFailed"))
        phone.server.answers["product.delete"] = .offline
        #expect(await session.delete(milk) == .writeNotSent)
        phone.server.answers["product.delete"] = .init(failure: .networkConnectionLost)
        #expect(await session.delete(milk) == .writeUnknown)
        #expect(session.notices.visible.isEmpty)

        phone.server.answers["product.delete"] = .ok
        let revision = session.reads.revision
        #expect(await session.delete(milk) == nil)
        #expect(session.notices.visible.map(\.phrase) == [.web("products.detail.deletedBody", ["name": "Leche entera"])])
        #expect(session.reads.revision == revision + 1)
    }

    /// The word leads and the colour follows; only two of them are good news.
    @Test func everyRatingHasItsWords() throws {
        let words: [Rating.Word] = [.excellent, .good, .poor, .bad]
        #expect(words.map(\.tone) == [.ok, .ok, .neutral, .danger])
        for key in words.map(\.key) + Rating.AdditiveRisk.order.map(\.key) {
            #expect(try catalogue(has: key), "\(key)")
        }
    }

    @Test func theSourceIsTheProductsPageOrTheSite() {
        #expect(Rating.source(barcode: "8480000123456").absoluteString == "https://world.openfoodfacts.org/product/8480000123456")
        #expect(Rating.source(barcode: "a/b c").absoluteString == "https://world.openfoodfacts.org/product/a%2Fb%20c")
        #expect(Rating.source(barcode: nil).absoluteString == "https://world.openfoodfacts.org")
    }
}

/// Whether the web has this sentence in both languages: a key that does not
/// exist would be shown to the person as it is.
func catalogue(has key: String) throws -> Bool {
    let strings = try #require(webCatalogue)
    return ["es", "en"].allSatisfy {
        strings[key]?["localizations"]?[$0]?["stringUnit"]?["value"]?.stringValue?.isEmpty == false
    }
}

/// Once: it takes a second to read.
private let webCatalogue: JSONValue? = {
    var root = URL(filePath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let file = root.appending(path: "App/Resources/Localizable.xcstrings")
    return (try? JSONValue.parse(Data(contentsOf: file)))?["strings"]
}()
