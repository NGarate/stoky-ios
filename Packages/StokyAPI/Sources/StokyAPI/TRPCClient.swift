import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Supplies the headers that prove who is calling.
public protocol RequestAuthorizer: Sendable {
    func authorizationHeaders() async -> [String: String]
}

/// For what is called before anybody has signed in.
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

    /// The typed output of a `TRPCClient.payload`, fresh or kept. A kept one
    /// that throws was written by another version of the app: ask again.
    public func decode(_ payload: JSONValue) throws -> Output {
        do {
            // shortcut: the payload is read twice, 0.25 s for 100 products when lists
            // still carried nutrition data; decode from the tree if one ever feels slow.
            return try ISO8601.decoder().decode(Output.self, from: payload.serialized())
        } catch {
            throw TRPCClientError.decoding(path: path, underlying: error)
        }
    }

    /// The same text for the same question: the path, and the input as it is
    /// sent, its keys sorted. Two servers or two people asking it share it, so
    /// the account belongs beside it.
    public func cacheKey(_ input: Input) throws -> String {
        let envelope = try input.envelope()
        return envelope == .undefined ? path : path + " " + String(decoding: try envelope.json.serialized(), as: UTF8.self)
    }
}

/// The error the server sent, in the shape tRPC's default formatter uses.
/// `httpStatus` is what the offline queue classifies on
/// (`stoky/src/lib/offline/classify.ts` reads `error.data.httpStatus`).
public struct TRPCError: Error, Equatable, Sendable {
    public var code: String
    public var httpStatus: Int
    /// An English transport string. Matched on, never shown.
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

/// What a call throws besides the transport's own `URLError`.
public enum TRPCClientError: Error, Sendable {
    /// Stoky refused or failed the call: a verdict.
    case server(TRPCError)
    /// Something answered and it was not tRPC: a captive portal's 200, a
    /// proxy's 502, the route's own plain-text 403, 413 or 415. Says nothing
    /// about whether the call was applied.
    case notTRPC(status: Int, body: String)
    /// The call **succeeded** and its payload was not what the model expected:
    /// a `DecodingError`, or a `SuperJSON.Failure`.
    case decoding(path: String, underlying: any Error)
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
    let transport: any HTTPTransport
    let authorizer: any RequestAuthorizer

    public init(server: ServerConfiguration, transport: any HTTPTransport,
                authorizer: any RequestAuthorizer = NoAuthorizer()) {
        self.server = server
        self.transport = transport
        self.authorizer = authorizer
    }

    public func call<I, O>(_ procedure: Procedure<I, O>, _ input: I) async throws -> O {
        try procedure.decode(await payload(procedure, input))
    }

    public func call<O>(_ procedure: Procedure<NoInput, O>) async throws -> O {
        try await call(procedure, NoInput())
    }

    /// What `procedure.decode` reads, for a cache to keep: decimals are numbers
    /// already and the envelope is gone. When the output is itself a
    /// `JSONValue` it is the payload as it was sent, decimals still the exact
    /// strings the server wrote.
    public func payload<I, O>(_ procedure: Procedure<I, O>, _ input: I) async throws -> JSONValue {
        let result = try await send(procedure.path, procedure.kind, input.envelope())
        do {
            let envelope = result["data"] ?? .null
            let json = try SuperJSON.unwrap(envelope)
            return O.self == JSONValue.self ? envelope["json"] ?? .null : json
        } catch {
            throw TRPCClientError.decoding(path: procedure.path, underlying: error)
        }
    }

    public func payload<O>(_ procedure: Procedure<NoInput, O>) async throws -> JSONValue {
        try await payload(procedure, NoInput())
    }

    /// The untyped entry the write queue uses: a persisted op knows its path
    /// and its input as a `JSONValue`, not as a Swift type.
    ///
    /// Returning means applied. The payload is not looked at: a queue that
    /// could fail to read a success would send the change again for ever.
    public func mutate(path: String, json: JSONValue, dateKeys: Set<String>) async throws {
        _ = try await send(path, .mutation, SuperJSON.envelope(json: json, dateKeys: dateKeys))
    }

    /// The `result` of a call that succeeded.
    private func send(_ path: String, _ kind: ProcedureKind, _ envelope: SuperJSON.Envelope) async throws -> JSONValue {
        let (data, response) = try await transport.send(makeRequest(path, kind, envelope))
        return try Self.result(of: data, response, path: path)
    }

    func makeRequest(_ path: String, _ kind: ProcedureKind, _ envelope: SuperJSON.Envelope) async throws -> URLRequest {
        var request = switch kind {
        case .query: server.request(try queryURL(path, envelope))
        case .mutation: server.request(server.trpcEndpoint.appendingPathComponent(path),
                                       body: try envelope.asJSON.serialized())
        }
        // Never read by the server; it tells an operator's access log which
        // client wrote a line, as the web's `react` and `queue` sources do.
        request.setValue("ios", forHTTPHeaderField: "x-trpc-source")
        for (name, value) in await authorizer.authorizationHeaders() {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// `GET /api/trpc/<path>?input=<urlencoded envelope>`. tRPC reads a missing
    /// `input` as `undefined`.
    private func queryURL(_ path: String, _ envelope: SuperJSON.Envelope) throws -> URL {
        var components = URLComponents(
            url: server.trpcEndpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if envelope != .undefined {
            let raw = String(decoding: try envelope.asJSON.serialized(), as: UTF8.self)
            components.queryItems = [URLQueryItem(name: "input", value: raw)]
            // `URLComponents` leaves `+` alone, which a server reads as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    /// The envelope decides, not the status: a 2xx with a `result` is a
    /// success, a tRPC `error` is a verdict, anything else is no answer.
    static func result(of data: Data, _ response: HTTPURLResponse, path: String) throws -> JSONValue {
        let status = response.statusCode
        if let body = try? JSONValue.parse(data) {
            if (200..<300).contains(status), let result = body["result"] { return result }
            if let error = body["error"]?["json"], let httpStatus = error["data"]?["httpStatus"]?.numberValue {
                throw TRPCClientError.server(TRPCError(
                    code: error["data"]?["code"]?.stringValue ?? "UNKNOWN",
                    httpStatus: Int(httpStatus),
                    message: error["message"]?.stringValue ?? "",
                    path: error["data"]?["path"]?.stringValue ?? path,
                    retryAfter: response.retryAfter))
            }
        }
        throw TRPCClientError.notTRPC(status: status, body: String(decoding: data.prefix(512), as: UTF8.self))
    }
}

extension HTTPURLResponse {
    /// `Retry-After` in seconds; the server never sends the date form.
    var retryAfter: Int? {
        value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
    }
}
