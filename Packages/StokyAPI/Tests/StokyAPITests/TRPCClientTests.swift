import Foundation
import XCTest
@testable import StokyAPI

final class TRPCClientTests: XCTestCase {
    func testQueryWithoutInputOmitsTheParameter() throws {
        let url = try TRPCClient.queryURL(testServer.trpcEndpoint, path: "auth.me", envelope: try NoInput().envelope())
        XCTAssertEqual(url.absoluteString, "https://stoky.example.org/api/trpc/auth.me")
    }

    func testQueryInputIsPercentEncodedEnvelope() throws {
        let envelope = try StockOverviewInput(search: "pan + sal", limit: 5).envelope()
        let url = try TRPCClient.queryURL(testServer.trpcEndpoint, path: "inventory.getStockOverview", envelope: envelope)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let raw = try XCTUnwrap(components.queryItems?.first(where: { $0.name == "input" })?.value)
        let decoded = try JSONValue.parse(Data(raw.utf8))

        XCTAssertEqual(decoded["json"]?["search"], "pan + sal")
        XCTAssertEqual(decoded["json"]?["limit"], 5)
        XCTAssertEqual(decoded["json"]?["sort"], "name")
        XCTAssertFalse(url.absoluteString.contains("+"), "a literal + would reach the server as a space")
    }

    func testMutationPostsTheEnvelopeWithHeaders() async throws {
        let transport = ScriptedTransport(body: try fixture("receipt-status"))
        let client = TRPCClient(server: testServer, transport: transport)
        _ = try await client.call(Procedures.Receipt.getStatus, ReceiptIDInput(receiptId: "cmg1rcpt"))

        // A second, mutating call to look at the body.
        let uuid = UUID()
        let input = Replayed(AddShoppingItemInput(shoppingListId: "l1", productId: "p1"),
                             replay: Replayable(idempotencyKey: uuid, composedByUserId: "cmg1usr"))
        let mutating = ScriptedTransport(body: Data("{\"result\":{\"data\":{\"json\":{\"id\":\"i1\",\"shoppingListId\":\"l1\",\"productId\":\"p1\",\"quantity\":1,\"unit\":null,\"isChecked\":false,\"checkedAt\":null,\"storeId\":null}}}}".utf8))
        let item = try await TRPCClient(server: testServer, transport: mutating).call(Procedures.Shopping.addItem, input)
        XCTAssertEqual(item.id, "i1")

        let request = try XCTUnwrap(mutating.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://stoky.example.org/api/trpc/shopping.addItem")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-trpc-source"), "ios")
        XCTAssertEqual(request.bodyJSON?["json"]?["quantity"], 1)
        XCTAssertEqual(request.bodyJSON?["json"]?["idempotencyKey"], .string(uuid.uuidString.lowercased()))

        let get = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(get.httpMethod, "GET")
        XCTAssertNil(get.httpBody)
    }

    func testDecodesDatesAndUndefinedFields() async throws {
        let client = TRPCClient(server: testServer, transport: ScriptedTransport(body: try fixture("product-list")))
        let page = try await client.call(Procedures.Product.list, ProductListInput())

        XCTAssertEqual(page.nextCursor, "cmg1def")
        let product = try XCTUnwrap(page.products.first)
        XCTAssertEqual(product.totalStock, 3)
        XCTAssertEqual(product.createdAt, ISO8601.date("2026-09-30T10:15:00.000Z"))
        XCTAssertEqual(product.openFoodFactsData?["nutriscore_grade"], "b")
    }

    func testReceiptStatusReport() async throws {
        let client = TRPCClient(server: testServer, transport: ScriptedTransport(body: try fixture("receipt-status")))
        let report = try await client.call(Procedures.Receipt.getStatus, ReceiptIDInput(receiptId: "cmg1rcpt"))
        XCTAssertEqual(report.status, .needsReview)
        XCTAssertTrue(report.status.isSettled)
        XCTAssertEqual(report.progress.processed, 3)
    }

    func testServerErrorCarriesCodeAndStatus() async throws {
        let client = TRPCClient(server: testServer, transport: ScriptedTransport(status: 401, body: try fixture("error-unauthorized")))
        do {
            _ = try await client.call(Procedures.Auth.me)
            XCTFail("expected a refusal")
        } catch TRPCClientError.server(let error) {
            XCTAssertEqual(error.code, "UNAUTHORIZED")
            XCTAssertEqual(error.httpStatus, 401)
            XCTAssertEqual(error.path, "auth.me")
            XCTAssertEqual(error.message, "Not signed in")
        }
    }

    func testThrottleReadsRetryAfter() async throws {
        let transport = ScriptedTransport(status: 429, body: try fixture("error-throttled"), headers: ["Retry-After": "120"])
        let client = TRPCClient(server: testServer, transport: transport)
        do {
            _ = try await client.mutate(path: "receipt.upload", json: ["fileBase64": "AA==", "mimeType": "image/jpeg"], dateKeys: [])
            XCTFail("expected a refusal")
        } catch TRPCClientError.server(let error) {
            XCTAssertEqual(error.httpStatus, 429)
            XCTAssertEqual(error.retryAfter, 120)
        }
    }

    func testNonJSONBodyKeepsTheStatus() async throws {
        let client = TRPCClient(server: testServer, transport: ScriptedTransport(status: 502, body: Data("Bad Gateway".utf8)))
        do {
            _ = try await client.call(Procedures.Auth.me)
            XCTFail("expected a failure")
        } catch TRPCClientError.unreadableResponse(let status, let body) {
            XCTAssertEqual(status, 502)
            XCTAssertEqual(body, "Bad Gateway")
        }
    }

    func testServerConfigurationStripsTrailingSlashes() {
        let server = ServerConfiguration(baseURL: URL(string: "http://stoky.local:3000///")!)
        XCTAssertEqual(server.trpcEndpoint.absoluteString, "http://stoky.local:3000/api/trpc")
        XCTAssertEqual(server.healthEndpoint.absoluteString, "http://stoky.local:3000/api/health")
    }

    func testBarcodeValidationMatchesZod() {
        XCTAssertTrue(BarcodeInput.isValid("8410000000017"))
        XCTAssertTrue(BarcodeInput.isValid(" 123456 "))
        XCTAssertFalse(BarcodeInput.isValid("12345"))
        XCTAssertFalse(BarcodeInput.isValid("123456789012345"))
        XCTAssertFalse(BarcodeInput.isValid("84100A0000017"))
    }
}
