import Foundation
import XCTest
@testable import StokyAPI

final class SuperJSONTests: XCTestCase {
    func testDateKeyPresentIsTagged() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let input = AddStockInput(productId: "p1", quantity: 2, unit: "unidad", expirationDate: date)
        let envelope = try input.envelope()

        XCTAssertEqual(envelope.json["expirationDate"], .string("2026-09-21T14:13:20.000Z"))
        XCTAssertEqual(envelope.meta, ["values": ["expirationDate": ["Date"]]])
    }

    func testAbsentDateKeyLeavesNoMeta() throws {
        let envelope = try AddStockInput(productId: "p1", quantity: 2, unit: "unidad").envelope()
        XCTAssertNil(envelope.meta)
        XCTAssertNil(envelope.json["expirationDate"], "a nil optional must omit the key, not send null")
    }

    func testReplayedFlattensTheEnvelopeKeys() throws {
        let uuid = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let input = Replayed(
            ConsumeStockInput(productId: "p1", quantity: 1, unit: "ud"),
            replay: Replayable(idempotencyKey: uuid, composedByUserId: "cmg1usr"))
        let json = try input.jsonValue()

        XCTAssertEqual(json["idempotencyKey"], "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        XCTAssertEqual(json["composedByUserId"], "cmg1usr")
        XCTAssertEqual(json["productId"], "p1")
        XCTAssertEqual(Replayed<ConsumeStockInput>.dateKeys, ["expirationDate"])
    }

    func testDiscriminatedUnionIsFlat() throws {
        let json = try ConfirmReceiptItemInput(receiptId: "r1", itemId: "i1", action: .match(productId: "p9")).jsonValue()
        XCTAssertEqual(json, ["receiptId": "r1", "itemId": "i1", "action": "MATCH", "productId": "p9"])

        let skip = try ConfirmReceiptItemInput(receiptId: "r1", itemId: "i1", action: .skip).jsonValue()
        XCTAssertEqual(skip["action"], "SKIP")
        XCTAssertNil(skip["productId"])
    }

    func testUnwrapAcceptsDateAndUndefinedTags() throws {
        let body = try JSONValue.parse(fixture("product-list"))
        let json = try SuperJSON.unwrap(body["result"]!["data"]!)
        XCTAssertEqual(json["nextCursor"], "cmg1def")
    }

    func testUnwrapRefusesATagItCannotRevive() throws {
        let body = try JSONValue.parse(fixture("unsupported-tag"))
        XCTAssertThrowsError(try SuperJSON.unwrap(body["result"]!["data"]!)) { error in
            XCTAssertEqual(error as? SuperJSON.Failure, .unsupportedTransform(path: "total", tag: "custom:Decimal"))
        }
    }

    func testRootTagIsChecked() throws {
        XCTAssertThrowsError(try SuperJSON.unwrap(["json": "x", "meta": ["values": ["bigint"]]]))
        XCTAssertNoThrow(try SuperJSON.unwrap(["json": "2026-10-06T00:00:00.000Z", "meta": ["values": ["Date"]]]))
    }

    func testPathWalk() {
        let tree: JSONValue = ["products": [["stockEntries": .null]]]
        XCTAssertEqual(tree.value(atPath: "products.0.stockEntries"), .null)
        XCTAssertNil(tree.value(atPath: "products.1"))
    }
}
