import Foundation

/// An input to a tRPC procedure.
///
/// `dateKeys` names the top-level keys whose Zod schema is `z.date()`, so the
/// superjson envelope can tag them. Leaving a key out is the bug that makes
/// the server answer `400 Expected date, received string`, which is why every
/// input type in `Inputs.swift` states its keys next to the schema it mirrors.
public protocol TRPCInput: Encodable, Sendable {
    static var dateKeys: Set<String> { get }
}

public extension TRPCInput {
    static var dateKeys: Set<String> { [] }

    /// The input as the server will see it, before the envelope.
    func jsonValue() throws -> JSONValue {
        try JSONValue.parse(ISO8601.encoder().encode(self))
    }

    func envelope() throws -> SuperJSON.Envelope {
        SuperJSON.envelope(json: try jsonValue(), dateKeys: Self.dateKeys)
    }
}

/// For procedures declared without `.input(...)`.
public struct NoInput: TRPCInput {
    public init() {}
}

/// `replayable` from `stoky/src/lib/validations/idempotency.ts`.
///
/// The key is the operation's own id, minted once on the device and kept
/// across every retry, so a request the network delivered but whose answer
/// was lost is answered again from the server's `MutationReplay` row instead
/// of being applied twice. `composedByUserId` is the signed-in user's cuid
/// (`auth.me` returns it); the server refuses a mismatch with 403.
public struct Replayable: Codable, Hashable, Sendable {
    public var idempotencyKey: String
    public var composedByUserId: String

    public init(idempotencyKey: UUID, composedByUserId: String) {
        // Zod's `.uuid()` accepts either case; lower case keeps the bytes the
        // server hashes identical to what the web sends.
        self.idempotencyKey = idempotencyKey.uuidString.lowercased()
        self.composedByUserId = composedByUserId
    }
}

/// A replayable mutation: the base input plus the two envelope keys, flat at
/// the top level, exactly as `.merge(replayable)` produces on the server.
public struct Replayed<Base: TRPCInput>: TRPCInput {
    public var base: Base
    public var replay: Replayable

    public init(_ base: Base, replay: Replayable) {
        self.base = base
        self.replay = replay
    }

    public static var dateKeys: Set<String> { Base.dateKeys }

    public func encode(to encoder: Encoder) throws {
        try base.encode(to: encoder)
        var container = encoder.container(keyedBy: Replayable.CodingKeys.self)
        try container.encode(replay.idempotencyKey, forKey: .idempotencyKey)
        try container.encode(replay.composedByUserId, forKey: .composedByUserId)
    }
}

extension Replayable {
    enum CodingKeys: String, CodingKey {
        case idempotencyKey
        case composedByUserId
    }
}
