import Foundation
import Testing
import StokyAPI
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Stoky that answers reads with what the test tells it to.
@MainActor
final class ReadServer: HTTPTransport {
    typealias Answer = FakeServer.Answer

    /// Each question: its path, and its input as text.
    var asked: [String] = []
    var answer: @MainActor (_ question: String) async throws -> Answer = { _ in .products("Leche") }

    nonisolated init() {}

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        let input = try items?.first.flatMap(\.value).map { try JSONValue.parse(Data($0.utf8)) }?["json"]
        let question = request.url!.lastPathComponent
            + (try input.map { " " + String(decoding: try $0.serialized(), as: UTF8.self) } ?? "")
        asked.append(question)
        let answer = try await answer(question)
        return (Data(answer.body.utf8),
                HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil)!)
    }
}

extension FakeServer.Answer {
    static func json(_ json: String) -> Self { Self(body: #"{"result":{"data":{"json":\#(json)}}}"#) }

    /// One product a name: `product.list` is kept on disk.
    static func products(_ names: String...) -> Self {
        json(#"{"products":[\#(names.map(product).joined(separator: ","))]}"#)
    }

    static func product(_ name: String) -> String {
        #"{"id":"\#(name)","name":"\#(name)","defaultUnit":"kg","createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-01T00:00:00.000Z"}"#
    }

    /// `price.getProductPrices` is not.
    static func prices(_ names: String...) -> Self { json("[\(names.map(product).joined(separator: ","))]") }

    static func history(_ ids: String..., next: String? = nil) -> Self {
        let entries = ids.map {
            #"{"id":"\#($0)","productId":"p","quantity":1,"unit":"kg","operationType":"PURCHASE","createdBy":"u","createdAt":"2026-01-01T00:00:00.000Z"}"#
        }
        return json(#"{"entries":[\#(entries.joined(separator: ","))]\#(next.map { #","nextCursor":"\#($0)""# } ?? "")}"#)
    }

    static let notFound = Self(
        status: 404, body: #"{"error":{"json":{"message":"no","code":-32004,"data":{"code":"NOT_FOUND","httpStatus":404}}}}"#)
}

/// One device: a clock, a disk and a server, over which caches are opened.
@MainActor
final class Shelf {
    let server = ReadServer()
    let root = FileManager.default.temporaryDirectory.appending(path: "stoky-\(UUID().uuidString)")
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var pauses: [TimeInterval] = []
    var reported: [any Error] = []

    deinit { try? FileManager.default.removeItem(at: root) }

    var reads: URL { reads(of: "cuser1") }
    func reads(of user: String) -> URL {
        AccountDirectory.url(for: Phone.configuration(), userId: user, in: root).appending(path: "reads")
    }
    var files: [URL] { (try? FileManager.default.contentsOfDirectory(at: reads, includingPropertiesForKeys: nil)) ?? [] }

    /// What a new launch of the app has.
    func open(user: String = "cuser1") -> ReadCache {
        ReadCache(client: TRPCClient(server: Phone.configuration(), transport: server), userId: user, root: root,
                  report: { [unowned self] in reported.append($0) },
                  now: { [unowned self] in clock }, pause: { [unowned self] in pauses.append($0) })
    }
}

/// `contracts/<path>.json`, as the server sent it.
func contract(_ path: String) throws -> Data {
    var root = URL(filePath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    return try Data(contentsOf: root.appending(path: "contracts/\(path).json"))
}

func captured<Input, Output>(_ procedure: Procedure<Input, Output>) throws -> Output {
    let envelope = try #require(JSONValue.parse(contract(procedure.path))["result"]?["data"])
    return try procedure.decode(SuperJSON.unwrap(envelope))
}

let offline = URLError(.notConnectedToInternet)

@MainActor
extension Loader where Output == ProductPage {
    var names: [String]? { value?.products.map(\.name) }
}

@MainActor
extension Loader where Output == [Product] {
    var names: [String]? { value?.map(\.name) }
}

@MainActor
func productList(_ search: String? = nil) -> Loader<ProductListInput, ProductPage> {
    Loader(Procedures.Product.list, ProductListInput(search: search))
}
