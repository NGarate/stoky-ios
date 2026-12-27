import Foundation

/// An input to a tRPC procedure.
///
/// `dateKeys` names the top-level keys whose Zod schema is `z.date()`, so the
/// superjson envelope can tag them. Leaving a key out is the bug that makes
/// the server answer `400 Expected date, received string`, which is why every
/// input type states its keys next to the schema it mirrors.
///
/// **`nil` omits a key; it does not send `null`.** A field the server clears on
/// an explicit `null` is a double optional: leave it `nil` to say nothing about
/// it, `.some(nil)` to clear it. Passing a variable that is already optional
/// does the second when it is `nil`, which is what a form's value means.
public protocol TRPCInput: Encodable, Sendable {
    static var dateKeys: Set<String> { get }
    func envelope() throws -> SuperJSON.Envelope
}

public extension TRPCInput {
    static var dateKeys: Set<String> { [] }

    /// The input as the server will see it, before the envelope. What the
    /// write queue persists.
    func jsonValue() throws -> JSONValue {
        try JSONValue.parse(ISO8601.encoder().encode(self))
    }

    func envelope() throws -> SuperJSON.Envelope {
        SuperJSON.envelope(json: try jsonValue(), dateKeys: Self.dateKeys)
    }
}

/// For procedures declared without `.input(...)`, or with `z.void()`, which
/// refuses `{}`.
public struct NoInput: TRPCInput {
    public init() {}
    public func envelope() -> SuperJSON.Envelope { .undefined }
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
        // The server compares the key as text, so one spelling: the web's.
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

    public func encode(to encoder: any Encoder) throws {
        try base.encode(to: encoder)
        try replay.encode(to: encoder)
    }
}
