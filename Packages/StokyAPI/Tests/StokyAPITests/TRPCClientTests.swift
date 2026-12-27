import Foundation
import Testing
@testable import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct TRPCRequestTests {
    @Test func aQueryWithoutInputHasNoParameter() async throws {
        let transport = ScriptedTransport(json: "[]")
        _ = try await transport.client.call(Procedures.Shopping.getBuyList)
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://stoky.example.org/api/trpc/shopping.getBuyList")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
    }

    /// `getExpiredItems` takes an object with nothing required in it, and a
    /// missing one is a 400.
    @Test func anEmptyInputIsStillSent() async throws {
        let transport = ScriptedTransport(json: "[]")
        _ = try await transport.client.call(Procedures.Inventory.getExpiredItems, ExpiredInput())
        #expect(transport.requests.first?.queryInput == ["json": [:]])
    }

    @Test func aQueryInputSurvivesTheURL() async throws {
        let transport = ScriptedTransport(json: #"{"products":[],"total":0,"page":1,"pageCount":1}"#)
        _ = try await transport.client.call(Procedures.Inventory.getStockOverview, StockOverviewInput(search: "pan + sal & más", limit: 5))
        let request = try #require(transport.requests.first)
        #expect(request.queryInput?["json"] == ["search": "pan + sal & más", "limit": 5, "page": 1, "sort": "name", "direction": "asc"])
        #expect(request.url?.absoluteString.contains("+") == false, "a literal + would reach the server as a space")
    }

    @Test func aMutationPostsItsEnvelope() async throws {
        let transport = ScriptedTransport(json: #"{"success":true}"#)
        let client = TRPCClient(server: testServer, transport: transport, authorizer: BearerAuthorizer(token: "raw.sig%3D"))
        let input = Replayed(ByID(id: "i1"), replay: Replayable(idempotencyKey: UUID(), composedByUserId: "u"))
        #expect(try await client.call(Procedures.Shopping.removeItem, input).success)

        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://stoky.example.org/api/trpc/shopping.removeItem")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer raw.sig%3D")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Stoky/1.0 (iPhone; iOS 26.0)")
        #expect(request.value(forHTTPHeaderField: "x-trpc-source") == "ios")
        #expect(!request.httpShouldHandleCookies)
        #expect(try request.bodyJSON == input.envelope().asJSON)
    }

    /// `z.void()` refuses `{"json":{}}`.
    @Test func aMutationWithoutInputPostsUndefined() async throws {
        let transport = ScriptedTransport(json: "null")
        #expect(try await transport.client.call(Procedures.Shopping.generateFromLowStock) == nil)
        #expect(transport.requests.first?.bodyJSON == ["json": nil, "meta": ["v": 1, "values": ["undefined"]]])
    }

    @Test func theQueuesEntryTagsItsDates() async throws {
        let transport = ScriptedTransport(json: "{}")
        try await transport.client.mutate(path: "inventory.addStock", json: ["expirationDate": "2026-10-06T00:00:00.000Z", "note": nil],
                                          dateKeys: ["expirationDate"])
        #expect(transport.requests.first?.bodyJSON == [
            "json": ["expirationDate": "2026-10-06T00:00:00.000Z", "note": nil],
            "meta": ["v": 1, "values": ["expirationDate": ["Date"]]],
        ])
    }

    @Test func theSameQuestionHasTheSameCacheKey() throws {
        #expect(try Procedures.Shopping.getBuyList.cacheKey(NoInput()) == "shopping.getBuyList")
        #expect(try Procedures.Inventory.getExpiredItems.cacheKey(ExpiredInput()) == "inventory.getExpiredItems {}")
        for _ in 0..<20 {
            #expect(try Procedures.Inventory.getStockOverview.cacheKey(StockOverviewInput(search: "pan", lowStock: true))
                == #"inventory.getStockOverview {"direction":"asc","limit":20,"lowStock":true,"page":1,"search":"pan","sort":"name"}"#)
        }
    }

    @Test func trailingSlashesAreDropped() {
        let server = ServerConfiguration(baseURL: URL(string: "http://stoky.local:3000///")!, userAgent: "")
        #expect(server.trpcEndpoint.absoluteString == "http://stoky.local:3000/api/trpc")
    }

    /// The two tables of `stoky/src/lib/auth/device-label.ts`, in its order.
    @Test(arguments: [("iPhone", "iOS"), ("iPad", "iPadOS")])
    func theServerCanNameTheDevice(_ model: String, system: String) {
        let agent = ServerConfiguration.userAgent(appVersion: "0.1.0", model: model, osVersion: "27.3.1")
        let systems = [(#"\biPad\b"#, "iPadOS"), (#"\b(?:iPhone|iPod)\b"#, "iOS")]
        #expect(agent.range(of: #"\bStoky\/"#, options: .regularExpression) != nil)
        #expect(systems.first { agent.range(of: $0.0, options: .regularExpression) != nil }?.1 == system)
    }
}

struct TRPCResponseTests {
    private func failure(of transport: ScriptedTransport) async -> [any Error] {
        var errors: [any Error] = []
        do { _ = try await transport.client.call(Procedures.Auth.me) } catch { errors.append(error) }
        do { try await transport.client.mutate(path: "auth.me", json: [:], dateKeys: []) } catch { errors.append(error) }
        return errors
    }

    @Test func aRefusalCarriesTheServersVerdict() async throws {
        let transport = ScriptedTransport(
            status: 429,
            body: #"{"error":{"json":{"message":"Too many uploads","code":-32029,"data":{"code":"TOO_MANY_REQUESTS","httpStatus":429,"path":"receipt.upload"}}}}"#,
            headers: ["Retry-After": "120"])
        let errors = await failure(of: transport)
        #expect(errors.count == 2)
        for error in errors {
            guard case TRPCClientError.server(let refusal) = error else { Issue.record("\(error)"); continue }
            #expect(refusal == TRPCError(code: "TOO_MANY_REQUESTS", httpStatus: 429, message: "Too many uploads",
                                         path: "receipt.upload", retryAfter: 120))
        }
    }

    /// The verdict is the envelope's, whatever a proxy did to the status.
    @Test func theStatusIsReadFromTheEnvelope() async throws {
        let transport = ScriptedTransport(
            status: 200, body: #"{"error":{"json":{"message":"Not signed in","code":-32001,"data":{"code":"UNAUTHORIZED","httpStatus":401}}}}"#)
        for error in await failure(of: transport) {
            guard case TRPCClientError.server(let refusal) = error else { Issue.record("\(error)"); continue }
            #expect(refusal.httpStatus == 401)
            #expect(refusal.path == "auth.me")
        }
    }

    @Test(arguments: [
        (200, "<html>Welcome to Airport WiFi</html>"), (502, "Bad Gateway"), (403, "Cross-site requests are refused"),
        (200, ""), (200, "null"), (200, #"{"status":"ok"}"#), (401, #"{"error":"login required"}"#),
        (500, #"{"error":{"json":{"message":"no data"}}}"#), (502, #"{"result":{"data":{"json":null}}}"#),
    ])
    func anythingElseIsNotAnAnswer(_ status: Int, body: String) async {
        let errors = await failure(of: ScriptedTransport(status: status, body: body))
        #expect(errors.count == 2)
        for error in errors {
            guard case TRPCClientError.notTRPC(status, body) = error else { Issue.record("\(error)"); continue }
        }
    }

    /// DOUBTS D10: the change was applied, so the queue must be told so.
    @Test(arguments: [#"{"result":{"data":{"json":"1","meta":{"values":["bigint"]}}}}"#, #"{"result":{}}"#,
                      #"{"result":{"data":{"json":{"id":7}}}}"#])
    func aSuccessNobodyCanReadIsStillASuccess(_ body: String) async throws {
        let transport = ScriptedTransport(body: body)
        try await transport.client.mutate(path: "inventory.consumeStock", json: [:], dateKeys: [])

        let error = await #expect(throws: TRPCClientError.self) { try await transport.client.call(Procedures.Auth.me) }
        guard case .decoding("auth.me", _) = error else { Issue.record("\(String(describing: error))"); return }
    }

    /// The read cache writes the payload to disk and decodes it on every read.
    @Test func aKeptPayloadDecodesToWhatTheCallGave() async throws {
        let transport = ScriptedTransport(
            json: #"[{"id":"i","name":"Pan","quantity":"1.5","unit":"kg","isChecked":false,"productId":"p","listId":"l","listName":"Casa","stock":"0","minStock":null}]"#,
            values: #"{"0.quantity":[["custom","decimal"]],"0.stock":[["custom","decimal"]]}"#)
        let payload = try await transport.client.payload(Procedures.Shopping.getBuyList)
        let kept = try JSONValue.parse(payload.serialized())
        #expect(try Procedures.Shopping.getBuyList.decode(kept) == [
            BuyListRow(id: "i", name: "Pan", quantity: 1.5, unit: "kg", productId: "p", listId: "l", listName: "Casa", stock: 0),
        ])

        let error = #expect(throws: TRPCClientError.self) { try Procedures.Shopping.getBuyList.decode(["another version's"]) }
        guard case .decoding("shopping.getBuyList", _) = error else { Issue.record("\(String(describing: error))"); return }
    }

    @Test func theTransportsOwnFailurePassesThrough() async {
        for error in await failure(of: ScriptedTransport(failure: URLError(.timedOut))) {
            #expect((error as? URLError)?.code == .timedOut)
        }
    }
}
