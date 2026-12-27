import Foundation
import Testing
@testable import StokyAPI

struct InputTests {
    @Test func aDateIsTaggedAndAnAbsentOneLeavesNoTrace() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let dated = try AddStockInput(productId: "p1", quantity: 2, unit: "unidad", expirationDate: date).envelope()
        #expect(dated.json["expirationDate"] == "2026-09-21T14:13:20.000Z")
        #expect(dated.meta == ["values": ["expirationDate": ["Date"]]])

        let undated = try AddStockInput(productId: "p1", quantity: 2, unit: "unidad").envelope()
        #expect(undated == SuperJSON.Envelope(json: ["productId": "p1", "quantity": 2, "unit": "unidad"]))
    }

    @Test func replayedPutsItsKeysBesideTheInputs() throws {
        let uuid = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let input = Replayed(ConsumeStockInput(productId: "p1", quantity: 1.5, unit: "kg", expirationDate: Date()),
                             replay: Replayable(idempotencyKey: uuid, composedByUserId: "cmg1usr"))
        let envelope = try input.envelope()
        #expect(envelope.json["idempotencyKey"] == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(envelope.json["composedByUserId"] == "cmg1usr")
        #expect(envelope.json["quantity"] == 1.5)
        #expect(envelope.meta == ["values": ["expirationDate": ["Date"]]])
    }

    @Test func aReceiptLinesDecisionIsFlat() throws {
        let input = ConfirmReceiptInput(receiptId: "r1", items: [
            ReceiptItemMatch(receiptItemId: "a", action: .match(productId: "p9")),
            ReceiptItemMatch(receiptItemId: "b", action: .create(customName: "Pan")),
            ReceiptItemMatch(receiptItemId: "c", action: .skip),
        ])
        #expect(try input.jsonValue() == ["receiptId": "r1", "items": [
            ["receiptItemId": "a", "action": "MATCH", "productId": "p9"],
            ["receiptItemId": "b", "action": "CREATE", "customName": "Pan"],
            ["receiptItemId": "c", "action": "SKIP"],
        ]])
    }

    @Test func aDoubleOptionalSaysNothingClearsOrSets() throws {
        #expect(try UpdateShoppingItemInput(id: "i", isChecked: true).jsonValue() == ["id": "i", "isChecked": true])

        let unitless: String? = nil
        #expect(try UpdateShoppingItemInput(id: "i", quantity: 2, quantityUnit: unitless, storeId: .some(nil)).jsonValue()
            == ["id": "i", "quantity": 2, "quantityUnit": nil, "storeId": nil])
        #expect(try UpdateShoppingItemInput(id: "i", quantity: 2, quantityUnit: "kg", storeId: "s").jsonValue()
            == ["id": "i", "quantity": 2, "quantityUnit": "kg", "storeId": "s"])

        #expect(try UpdateProductInput(id: "p", name: "Pan", brand: .some(nil), minStock: .some(nil)).jsonValue()
            == ["id": "p", "name": "Pan", "brand": nil, "minStock": nil])
    }

    @Test func receiptDetailsAlwaysSendTheDateAndTheTotal() throws {
        let cleared = try UpdateReceiptDetailsInput(receiptId: "r", purchaseDate: nil, totalAmount: nil).envelope()
        #expect(cleared == SuperJSON.Envelope(json: ["receiptId": "r", "purchaseDate": nil, "totalAmount": nil]))

        let filled = try UpdateReceiptDetailsInput(
            receiptId: "r", storeName: "Mercado", purchaseDate: Date(timeIntervalSince1970: 0), totalAmount: 12.5).envelope()
        #expect(filled.json == ["receiptId": "r", "storeName": "Mercado",
                                "purchaseDate": "1970-01-01T00:00:00.000Z", "totalAmount": 12.5])
        #expect(filled.meta == ["values": ["purchaseDate": ["Date"]]])
    }

    /// `/^\d{6,14}$/` after a trim: `productByBarcodeSchema`.
    @Test(arguments: [("8410000000017", true), (" 123456\n", true), ("12345", false), ("123456789012345", false),
                      ("84100A0000017", false), ("٨٤١٠٠٠٠٠", false), ("", false)])
    func barcodes(_ text: String, isValid: Bool) {
        #expect(BarcodeInput.isValid(text) == isValid)
    }
}

struct SuperJSONTests {
    @Test func decimalsBecomeNumbersWhereverTheyAre() throws {
        let envelope = try JSONValue.parse(Data(#"""
        {"json":{"totalAmount":"12.5","items":[{"quantity":"1"},{"quantity":"-0.333","note":"0.333"}],"createdAt":"2026-10-06T09:00:00.000Z","next":null},
         "meta":{"values":{"totalAmount":[["custom","decimal"]],"items.0.quantity":[["custom","decimal"]],
           "items.1.quantity":[["custom","decimal"]],"createdAt":["Date"],"next":["undefined"]},"v":1}}
        """#.utf8))
        #expect(try SuperJSON.unwrap(envelope) == [
            "totalAmount": 12.5, "items": [["quantity": 1], ["quantity": -0.333, "note": "0.333"]],
            "createdAt": "2026-10-06T09:00:00.000Z", "next": nil,
        ])
    }

    @Test(arguments: [("999999999.999", 999_999_999.999), ("9999999999.99", 9_999_999_999.99), ("1e-7", 0.0000001),
                      ("0.33333333333333333333", 1.0 / 3)])
    func aDecimalAtTheRoot(_ text: String, number: Double) throws {
        let envelope: JSONValue = ["json": .string(text), "meta": ["values": [["custom", "decimal"]]]]
        #expect(try SuperJSON.unwrap(envelope) == .number(number))
    }

    @Test(arguments: [["bigint"], [["custom", "Decimal"]], ["map", ["0": ["Date"]]], []] as [JSONValue])
    func aTagItCannotReviveIsRefused(_ tags: JSONValue) {
        #expect(throws: SuperJSON.Failure.self) {
            try SuperJSON.unwrap(["json": ["total": "1"], "meta": ["values": ["total": tags]]])
        }
        #expect(throws: SuperJSON.Failure.self) {
            try SuperJSON.unwrap(["json": "1", "meta": ["values": tags]])
        }
    }

    @Test(arguments: [("total", "abc"), ("total", "NaN"), ("total", 5), ("other", "1"), ("total.0", "1")] as [(String, JSONValue)])
    func aDecimalThatIsNotThereIsRefused(_ path: String, value: JSONValue) {
        #expect(throws: SuperJSON.Failure.unsupportedTransform(path: path, tag: "decimal")) {
            try SuperJSON.unwrap(["json": ["total": value], "meta": ["values": [path: [["custom", "decimal"]]]]] as JSONValue)
        }
    }

    /// The writing must not lose the millisecond the reading found.
    @Test func everyMillisecondSurvivesTheRoundTrip() throws {
        for millisecond in 0..<1000 {
            let text = "2026-10-06T23:59:59.\(String(1000 + millisecond).dropFirst())Z"
            #expect(ISO8601.string(try #require(ISO8601.date(text))) == text)
        }
        #expect(ISO8601.date("2026-10-06T10:15:00Z") == ISO8601.date("2026-10-06T10:15:00.000Z"))
        #expect(ISO8601.date("6 oct 2026") == nil)
    }
}
