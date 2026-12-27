import Foundation
import Testing
import StokyAPI
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let day: TimeInterval = 24 * 60 * 60

/// A Stoky that remembers what it applied by idempotency key, as `replay.ts`
/// does, and answers what the test tells it to.
@MainActor
final class FakeServer: HTTPTransport {
    struct Answer {
        var status = 200
        var body = #"{"result":{"data":{"json":{"success":true}}}}"#
        var headers: [String: String] = [:]

        static let ok = Answer()
        static func refusal(_ status: Int, retryAfter: Int? = nil) -> Answer {
            Answer(status: status,
                   body: #"{"error":{"json":{"message":"no","code":-32000,"data":{"code":"X","httpStatus":\#(status)}}}}"#,
                   headers: retryAfter.map { ["Retry-After": String($0)] } ?? [:])
        }
        static let portal = Answer(body: "<html>Acepta las condiciones</html>")

        /// `contracts/error.<name>.json`, as the server sent it.
        static func captured(_ name: String) throws -> Answer {
            var root = URL(filePath: #filePath)
            for _ in 0..<5 { root.deleteLastPathComponent() }
            let data = try Data(contentsOf: root.appending(path: "contracts/error.\(name).json"))
            let body = try JSONValue.parse(data)
            var headers: [String: String] = [:]
            if case .object(let members)? = body["headers"] { headers = members.compactMapValues(\.stringValue) }
            let status = try #require(body["error"]?["json"]?["data"]?["httpStatus"]?.numberValue)
            return Answer(status: Int(status), body: String(decoding: data, as: UTF8.self), headers: headers)
        }
    }

    struct Received {
        var path: String
        var body: JSONValue
        var id: String { body["json"]?["idempotencyKey"]?.stringValue ?? "" }
        /// The `id` or `productId` of the input: the letter a test gave it.
        var name: String { (body["json"]?["id"] ?? body["json"]?["productId"])?.stringValue ?? "" }
    }

    var received: [Received] = []
    var names: [String] { received.map(\.name) }
    /// What a person would find changed, once per key.
    var applied: Set<String> = []
    var concurrent = 0
    var mostConcurrent = 0
    /// Throwing is a lost reply: by then the change has been applied.
    var answer: @MainActor (Received) async throws -> Answer = { _ in .ok }

    nonisolated init() {}

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let received = Received(path: request.url!.lastPathComponent, body: try JSONValue.parse(request.httpBody!))
        self.received.append(received)
        concurrent += 1
        mostConcurrent = max(mostConcurrent, concurrent)
        defer { concurrent -= 1 }
        let answer: Answer
        do {
            answer = try await self.answer(received)
        } catch {
            applied.insert(received.id)
            throw error
        }
        if answer.body == Answer.ok.body { applied.insert(received.id) }
        return (Data(answer.body.utf8),
                HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
    }
}

/// Holds a send until it is opened.
@MainActor
final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    /// How many sends have got as far as here.
    private(set) var arrivals = 0

    func pass() async {
        arrivals += 1
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func arrival() async {
        while arrivals == 0 { await Task.yield() }
    }
}

/// One device: a clock, a disk and a server, over which queues are opened.
@MainActor
final class Phone {
    let server = FakeServer()
    let root: URL
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    /// The jitter of every wait: half its ceiling.
    var random = 0.5

    init(root: URL = FileManager.default.temporaryDirectory.appending(path: "stoky-\(UUID().uuidString)")) {
        self.root = root
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var file: URL { directory().appending(path: "queue.json") }

    func directory(server: String = "https://stoky.example.org", user: String = "cuser1") -> URL {
        AccountDirectory.url(for: Self.configuration(server), userId: user, in: root)
    }

    static func configuration(_ url: String = "https://stoky.example.org") -> ServerConfiguration {
        ServerConfiguration(baseURL: URL(string: url)!, userAgent: "Stoky/1.0 (iPhone; iOS 26.0)")
    }

    func open(server url: String = "https://stoky.example.org", user: String = "cuser1", household: String = "h1") -> WriteQueue {
        WriteQueue(client: TRPCClient(server: Self.configuration(url), transport: server),
                   userId: user, householdId: household, root: root,
                   now: { [unowned self] in clock }, random: { [unowned self] in random })
    }
}

@MainActor
extension WriteQueue {
    /// Ticks an item off the list.
    @discardableResult
    func tick(_ item: String, hold: TimeInterval = 0) throws -> UUID {
        try enqueue(Procedures.Shopping.updateItem, UpdateShoppingItemInput(id: item, isChecked: true),
                    labelKey: "offline.tickedOff", labelValues: ["name": .string(item)], hold: hold)
    }

    @discardableResult
    func consume(_ product: String) throws -> UUID {
        try enqueue(Procedures.Inventory.consumeStock, ConsumeStockInput(productId: product, quantity: 1, unit: "L"),
                    labelKey: "offline.usedUp")
    }

    var pendingNames: [String] { state.pending.map(\.name) }
    var failedNames: [String] { state.failed.map(\.operation.name) }
    var reasons: [FailureReason] { state.failed.map(\.reason) }
    var sync: SyncState { SyncStatus(of: state).state }
}

extension QueuedOperation {
    var name: String { (input["id"] ?? input["productId"] ?? input["barcode"])?.stringValue ?? "" }
}
