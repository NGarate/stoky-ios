import Foundation
import XCTest
@testable import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let testServer = ServerConfiguration(baseURL: URL(string: "https://stoky.example.org/")!)

func fixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// Answers every request with the same scripted response and records what it
/// was asked, so a test can look at the request the client built.
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    let status: Int
    let body: Data
    let headers: [String: String]
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    init(status: Int = 200, body: Data = Data("{\"result\":{\"data\":{\"json\":null}}}".utf8), headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.headers = headers
    }

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (body, response)
    }
}

extension URLRequest {
    var bodyJSON: JSONValue? {
        httpBody.flatMap { try? JSONValue.parse($0) }
    }
}
