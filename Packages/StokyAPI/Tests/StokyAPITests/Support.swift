import Foundation
@testable import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let testServer = ServerConfiguration(
    baseURL: URL(string: "https://stoky.example.org/")!,
    userAgent: ServerConfiguration.userAgent(appVersion: "1.0", model: "iPhone", osVersion: "26.0"))

/// Answers every request with the same scripted response and records what it
/// was asked, so a test can look at the request the client built.
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    let status: Int
    let body: String
    let headers: [String: String]
    let failure: URLError?
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    init(status: Int = 200, body: String = "", headers: [String: String] = [:], failure: URLError? = nil) {
        self.status = status
        self.body = body
        self.headers = headers
        self.failure = failure
    }

    /// A tRPC success, `values` being superjson's `meta.values`.
    convenience init(json: String, values: String = "{}") {
        self.init(body: #"{"result":{"data":{"json":\#(json),"meta":{"values":\#(values)}}}}"#)
    }

    var requests: [URLRequest] { lock.withLock { _requests } }
    var client: TRPCClient { TRPCClient(server: testServer, transport: self) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        if let failure { throw failure }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (Data(body.utf8), response)
    }
}

extension URLRequest {
    var bodyJSON: JSONValue? {
        httpBody.flatMap { try? JSONValue.parse($0) }
    }

    /// The `input` of a tRPC query, decoded.
    var queryInput: JSONValue? {
        url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "input" }?.value
            .flatMap { try? JSONValue.parse(Data($0.utf8)) }
    }
}
