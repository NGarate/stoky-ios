import Foundation
import Testing
@testable import StokyAPI

/// What is particular in reading each router's rows. The full rows are checked
/// against answers captured from the server.
struct RouterTests {
    static let product = #"{"id":"p","name":"Leche","barcode":null,"brand":null,"category":null,"imageUrl":null,"defaultUnit":"unidad","minStock":"2","openFoodFactsData":{"nutriscore_grade":"b"},"householdId":"h","createdAt":"2026-09-30T10:15:00.000Z","updatedAt":"2026-10-01T08:00:00.000Z""#
    static let decimal = #"[["custom","decimal"]]"#

    @Test func productsHaveTheirStockAndNestedOnesDoNot() async throws {
        let page = try await ScriptedTransport(
            json: #"{"products":[\#(Self.product),"_count":{"stockEntries":3},"totalStock":"2.5"}],"nextCursor":null}"#,
            values: #"{"products.0.minStock":\#(Self.decimal),"products.0.totalStock":\#(Self.decimal),"products.0.createdAt":["Date"],"products.0.updatedAt":["Date"],"nextCursor":["undefined"]}"#
        ).client.call(Procedures.Product.list, ProductListInput())
        let product = try #require(page.products.first)
        #expect(product.totalStock == 2.5)
        #expect(product.minStock == 2)
        #expect(product.createdAt == ISO8601.date("2026-09-30T10:15:00.000Z"))
        #expect(product.openFoodFactsData?["nutriscore_grade"] == "b")
        #expect(page.nextCursor == nil)

        let scan = try await ScriptedTransport(
            json: #"{"product":\#(Self.product)},"source":"open_food_facts"}"#, values: #"{"product.minStock":\#(Self.decimal)}"#
        ).client.call(Procedures.Product.scanBarcode, BarcodeInput(barcode: "8410000000017"))
        #expect(scan.source == .openFoodFacts)
        #expect(scan.product?.totalStock == nil)
    }

    @Test func aNullAnswerIsNil() async throws {
        #expect(try await ScriptedTransport(json: "null").client.call(Procedures.Product.getByBarcode, BarcodeInput(barcode: "123456")) == nil)
        #expect(try await ScriptedTransport(json: "null").client.call(Procedures.Shopping.getAutoList) == nil)
    }

    @Test func aConsumeAnswersOneEntryPerBatch() async throws {
        let entry = #"{"id":"e","productId":"p","quantity":"-1","remaining":null,"unit":"unidad","expirationDate":null,"locationId":null,"operationType":"CONSUME","note":null,"receiptItemId":null,"batchId":"b","createdBy":"u","createdAt":"2026-10-06T09:00:00.000Z","product":\#(Self.product)},"location":null}"#
        let entries = try await ScriptedTransport(
            json: "[\(entry)]", values: #"{"0.quantity":\#(Self.decimal),"0.product.minStock":\#(Self.decimal)}"#
        ).client.call(Procedures.Inventory.consumeStock,
                      Replayed(ConsumeStockInput(productId: "p", quantity: 1, unit: "unidad"),
                               replay: Replayable(idempotencyKey: UUID(), composedByUserId: "u")))
        #expect(entries.map(\.quantity) == [-1])
        #expect(entries.first?.product?.name == "Leche")
    }

    @Test func countsAreReadFromPrismasKey() async throws {
        let tree = try await ScriptedTransport(
            json: #"[{"id":"a","name":"Cocina","parentId":null,"householdId":"h","_count":{"stockEntries":4},"children":[{"id":"b","name":"Nevera","parentId":"a","householdId":"h","_count":{"stockEntries":0},"children":[]}]}]"#
        ).client.call(Procedures.Location.getTree)
        #expect(tree.first?.count?.stockEntries == 4)
        #expect(tree.first?.children?.first?.count?.stockEntries == 0)

        let receipts = try await ScriptedTransport(
            json: #"{"items":[{"id":"r","status":"NEEDS_REVIEW","storeId":"s","store":{"id":"s","name":"Mercado"},"purchaseDate":null,"totalAmount":null,"createdAt":"2026-10-06T09:00:00.000Z","_count":{"items":7}}],"nextCursor":null}"#
        ).client.call(Procedures.Receipt.list, ReceiptListInput())
        #expect(receipts.items.first?.count?.items == 7)
        #expect(receipts.items.first?.store?.name == "Mercado")
    }

    @Test func aReceiptLineCarriesItsCandidatesUntilItIsApplied() async throws {
        let line = #""id":"i","receiptId":"r","rawText":"LECHE ENT","parsedName":null,"parsedPrice":"1.2","parsedQuantity":null,"matchedProductId":null,"matchConfidence":0.71,"matchStatus":"AUTO_MATCHED","matchedProduct":null"#
        let header = #""id":"r","status":"NEEDS_REVIEW","storeId":null,"store":null,"purchaseDate":null,"totalAmount":"1.2","createdAt":"2026-10-06T09:00:00.000Z""#
        let receipt = try await ScriptedTransport(
            json: #"{\#(header),"ticketQuad":[[0,0],[1,0],[1,0.5],[0,0.5]],"printedArticles":null,"items":[{\#(line),"candidates":[{"productId":"p","name":"Leche","similarity":0.71}]}]}"#,
            values: #"{"totalAmount":\#(Self.decimal),"items.0.parsedPrice":\#(Self.decimal)}"#
        ).client.call(Procedures.Receipt.getReceiptWithItems, ReceiptIDInput(receiptId: "r"))
        #expect(receipt.items.first?.candidates?.first?.id == "p")
        #expect(receipt.items.first?.parsedPrice == 1.2)
        #expect(receipt.ticketQuad?[2] == [1, 0.5])

        // A line without a price writes no price record, and superjson keeps
        // the key as `undefined`.
        let summary = try await ScriptedTransport(
            json: #"{"receipt":{\#(header),"items":[],"_count":{"items":3}},"itemsAdded":1,"pricesRecorded":0,"linesNotApplied":2,"totalAmount":"1.2","items":[{\#(line),"stockEntry":null,"priceRecord":null}]}"#,
            values: #"{"receipt.totalAmount":\#(Self.decimal),"totalAmount":\#(Self.decimal),"items.0.parsedPrice":\#(Self.decimal),"items.0.stockEntry":["undefined"],"items.0.priceRecord":["undefined"]}"#
        ).client.call(Procedures.Receipt.getAppliedSummary, ReceiptIDInput(receiptId: "r"))
        #expect(summary.totalAmount == 1.2)
        #expect(summary.items.first?.priceRecord == nil)
    }

    /// The web reads it as the default too, and `auth.me` must not fail for it.
    @Test func anUnknownSnackbarDurationIsTheDefault() throws {
        #expect(try JSONDecoder().decode([SnackbarDuration].self, from: Data(#"["long","eternal"]"#.utf8)) == [.long, .default])
    }

    /// The web writes the exact decimals, as strings, to the file it saves.
    @Test func theExportIsLeftAsItWasSent() async throws {
        let export = try await ScriptedTransport(
            json: #"{"receipts":[{"totalAmount":"12.5"}]}"#, values: #"{"receipts.0.totalAmount":\#(Self.decimal)}"#
        ).client.call(Procedures.Data.exportHousehold)
        #expect(export == ["receipts": [["totalAmount": "12.5"]]])
    }

    /// `QUEUEABLE` in `stoky/src/lib/offline/queue.ts`.
    @Test func whatMayBeQueued() {
        #expect(Procedures.queueable == [
            "inventory.addStock": ["expirationDate"], "inventory.consumeStock": ["expirationDate"],
            "shopping.addItem": [], "shopping.updateItem": [], "shopping.removeItem": [], "product.resolveScan": [],
        ])
    }
}
