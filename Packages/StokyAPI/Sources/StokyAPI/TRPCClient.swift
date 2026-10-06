import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a Stoky server is and how this app identifies itself to it.
public struct ServerConfiguration: Hashable, Sendable {
    /// The origin the operator published, e.g. `https://stoky.example.org`.
    /// Never ends in a slash; `/api/trpc` and `/api/auth` hang off it.
    public var baseURL: URL
    public var userAgent: String

    public init(baseURL: URL, userAgent: String = "Stoky-iOS") {
        var normalized = baseURL.absoluteString
        while normalized.hasSuffix("/") { normalized.removeLast() }
        self.baseURL = URL(string: normalized) ?? baseURL
        self.userAgent = userAgent
    }

    public var trpcEndpoint: URL { baseURL.appendingPathComponent("api/trpc") }
    public var authEndpoint: URL { baseURL.appendingPathComponent("api/auth") }
    public var healthEndpoint: URL { baseURL.appendingPathComponent("api/health") }
}

/// Something that performs an HTTP request. `URLSession` in the app; a
/// scripted double in tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: HTTPTransport {
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TRPCClientError.notHTTP
        }
        return (data, http)
    }
}

/// Supplies the headers that prove who is calling. Today that is nothing
/// (the session rides in the cookie jar); the bearer-token design in
/// `docs/PLAN.md` slots in here without touching the client.
public protocol RequestAuthorizer: Sendable {
    func authorizationHeaders() async -> [String: String]
}

public struct NoAuthorizer: RequestAuthorizer {
    public init() {}
    public func authorizationHeaders() async -> [String: String] { [:] }
}

public enum ProcedureKind: Sendable {
    case query
    case mutation
}

/// One procedure of the Stoky router: its dotted path, whether it is a query
/// (GET) or a mutation (POST), and the types either side of the wire.
public struct Procedure<Input: TRPCInput, Output: Decodable & Sendable>: Sendable {
    public let path: String
    public let kind: ProcedureKind

    public init(_ path: String, _ kind: ProcedureKind) {
        self.path = path
        self.kind = kind
    }
}

/// The error the server sent, in the shape tRPC's default formatter uses.
/// `httpStatus` is what the offline queue classifies on
/// (`stoky/src/lib/offline/classify.ts` reads `error.data.httpStatus`).
public struct TRPCError: Error, Equatable, Sendable {
    public var code: String
    public var httpStatus: Int
    public var message: String
    public var path: String?
    /// `Retry-After` in seconds when the server throttled the call.
    public var retryAfter: Int?

    public init(code: String, httpStatus: Int, message: String, path: String? = nil, retryAfter: Int? = nil) {
        self.code = code
        self.httpStatus = httpStatus
        self.message = message
        self.path = path
        self.retryAfter = retryAfter
    }
}

public enum TRPCClientError: Error, Sendable {
    /// The transport returned something that is not HTTP.
    case notHTTP
    /// The server answered, but not with a tRPC envelope we could read.
    /// Carries the status so the queue can still classify it.
    case unreadableResponse(status: Int, body: String)
    /// The server refused or failed the call.
    case server(TRPCError)
    /// The envelope was fine and the payload was not what the model expected.
    case decoding(path: String, underlying: Error)
    /// The payload used a superjson transform this client does not revive.
    case transform(SuperJSON.Failure)
}

/// A tRPC 11 client that speaks the non-batched HTTP wire format.
///
/// One request per call, never `?batch=1`. That is what the web's own
/// offline sender does (`stoky/src/lib/offline/sender.ts`): a batch couples
/// the fate of unrelated operations, and the queue needs to know which one
/// failed. The web's screens use the streaming batch link for reads; here a
/// screen's reads are few and the cost of a round trip per query is lower
/// than carrying a second wire format.
public struct TRPCClient: Sendable {
    public let server: ServerConfiguration
    let transport: HTTPTransport
    let authorizer: RequestAuthorizer
    let timeout: TimeInterval

    /// 15 seconds, the same as the web queue's per-operation abort.
    public init(
        server: ServerConfiguration,
        transport: HTTPTransport,
        authorizer: RequestAuthorizer = NoAuthorizer(),
        timeout: TimeInterval = 15
    ) {
        self.server = server
        self.transport = transport
        self.authorizer = authorizer
        self.timeout = timeout
    }

    public func call<I, O>(_ procedure: Procedure<I, O>, _ input: I) async throws -> O {
        let request = try await makeRequest(procedure.path, procedure.kind, envelope: input.envelope())
        let (data, response) = try await transport.send(request)
        let json = try Self.unwrap(data: data, response: response, path: procedure.path)
        do {
            return try ISO8601.decoder().decode(O.self, from: json.serialized())
        } catch {
            throw TRPCClientError.decoding(path: procedure.path, underlying: error)
        }
    }

    public func call<O>(_ procedure: Procedure<NoInput, O>) async throws -> O {
        try await call(procedure, NoInput())
    }

    /// The untyped entry the write queue uses: a persisted op knows its path
    /// and its input as a `JSONValue`, not as a Swift type.
    public func mutate(path: String, json: JSONValue, dateKeys: Set<String>) async throws -> JSONValue {
        let envelope = SuperJSON.envelope(json: json, dateKeys: dateKeys)
        let request = try await makeRequest(path, .mutation, envelope: envelope)
        let (data, response) = try await transport.send(request)
        return try Self.unwrap(data: data, response: response, path: path)
    }

    // MARK: Requests

    func makeRequest(_ path: String, _ kind: ProcedureKind, envelope: SuperJSON.Envelope) async throws -> URLRequest {
        var request: URLRequest
        switch kind {
        case .query:
            request = URLRequest(url: try Self.queryURL(server.trpcEndpoint, path: path, envelope: envelope))
            request.httpMethod = "GET"
        case .mutation:
            request = URLRequest(url: server.trpcEndpoint.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.httpBody = try envelope.asJSON.serialized()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(server.userAgent, forHTTPHeaderField: "User-Agent")
        // Never read by the server; it tells an operator's access log which
        // client wrote a line, as the web's `react` and `queue` sources do.
        request.setValue("ios", forHTTPHeaderField: "x-trpc-source")
        for (name, value) in await authorizer.authorizationHeaders() {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// `GET /api/trpc/<path>?input=<urlencoded envelope>`. A `NoInput` call
    /// omits the parameter: tRPC treats a missing `input` as `undefined`.
    static func queryURL(_ endpoint: URL, path: String, envelope: SuperJSON.Envelope) throws -> URL {
        var components = URLComponents(url: endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if case .object(let members) = envelope.json, members.isEmpty, envelope.meta == nil {
            return components.url!
        }
        let raw = String(decoding: try envelope.asJSON.serialized(), as: UTF8.self)
        components.queryItems = [URLQueryItem(name: "input", value: raw)]
        // `URLComponents` leaves `+` and `&` inside a value alone where a
        // server would misread them; encode them by hand.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    // MARK: Responses

    static func unwrap(data: Data, response: HTTPURLResponse, path: String) throws -> JSONValue {
        let body: JSONValue
        do {
            body = try JSONValue.parse(data)
        } catch {
            throw TRPCClientError.unreadableResponse(
                status: response.statusCode,
                body: String(decoding: data.prefix(512), as: UTF8.self))
        }

        if let error = body["error"] {
            throw TRPCClientError.server(try parseError(error, response: response, path: path))
        }

        guard let data = body["result"]?["data"] else {
            throw TRPCClientError.unreadableResponse(
                status: response.statusCode,
                body: String(decoding: data.prefix(512), as: UTF8.self))
        }
        do {
            return try SuperJSON.unwrap(data)
        } catch let failure as SuperJSON.Failure {
            throw TRPCClientError.transform(failure)
        }
    }

    /// The error envelope is transformed too: `{"error":{"json":{...}}}`.
    static func parseError(_ error: JSONValue, response: HTTPURLResponse, path: String) throws -> TRPCError {
        let shape = error["json"] ?? error
        let data = shape["data"]
        let status = data?["httpStatus"]?.numberValue.map(Int.init) ?? response.statusCode
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
        return TRPCError(
            code: data?["code"]?.stringValue ?? "UNKNOWN",
            httpStatus: status,
            message: shape["message"]?.stringValue ?? "",
            path: data?["path"]?.stringValue ?? path,
            retryAfter: retryAfter)
    }
}
