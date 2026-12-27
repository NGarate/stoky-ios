import Foundation

/// The superjson envelope tRPC puts around every input and output.
///
/// Stoky's router is created with `transformer: superjson`, with Prisma's
/// `Decimal` registered on it (`stoky/src/lib/superjson.ts`), so the wire never
/// carries a bare JSON value: it carries
/// `{"json": <value>, "meta": {"v": 1, "values": {<path>: [<tag>]}}}`. Three tags are
/// understood:
///
/// - `Date` — the value at the path is an ISO string. On an input the tag is
///   what makes Zod's `z.date()` accept it.
/// - `undefined` — the value is a `null` standing in for no value at all.
///   Decoding it as an absent optional is exactly right.
/// - `["custom","decimal"]` — every quantity and amount of money in an output:
///   a JSON string holding the exact decimal, which `unwrap` turns into a
///   number. Inputs send plain numbers, untagged.
///
/// Anything else (`bigint`, `map`, `set`, another custom class) would decode
/// silently wrong, so it is refused loudly instead.
public enum SuperJSON {
    public struct Envelope: Equatable, Sendable {
        public var json: JSONValue
        public var meta: JSONValue?

        public init(json: JSONValue, meta: JSONValue? = nil) {
            self.json = json
            self.meta = meta
        }

        /// How superjson writes `undefined`: what a procedure without input,
        /// `z.void()` included, is given.
        static let undefined = Envelope(json: .null, meta: ["v": 1, "values": ["undefined"]])

        public var asJSON: JSONValue {
            var members: [String: JSONValue] = ["json": json]
            if let meta { members["meta"] = meta }
            return .object(members)
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// A `meta.values` tag this client does not know how to revive, or a
        /// decimal that is not where its tag says.
        case unsupportedTransform(path: String, tag: String)
        /// The envelope has no `json` member, or its `meta` is not superjson's.
        case malformed
    }

    /// Wraps an already-encoded input, tagging the top-level date keys that are
    /// present. Only top-level keys: no Stoky input nests a date, and the day
    /// one does this is the function that must learn about paths.
    public static func envelope(json: JSONValue, dateKeys: Set<String>) -> Envelope {
        guard case .object(let members) = json else { return Envelope(json: json) }
        let present = dateKeys.filter { key in
            if let value = members[key], !value.isNull { return true }
            return false
        }
        guard !present.isEmpty else { return Envelope(json: json) }
        var values: [String: JSONValue] = [:]
        for key in present { values[key] = ["Date"] }
        return Envelope(json: json, meta: ["v": 1, "values": .object(values)])
    }

    /// The value inside an envelope, its decimals as numbers. Refuses an
    /// envelope whose `meta` could not be honoured.
    public static func unwrap(_ envelope: JSONValue) throws -> JSONValue {
        guard var json = envelope["json"] else { throw Failure.malformed }
        switch envelope["meta"]?["values"] {
        case nil:
            break
        case .array(let tags):
            // The root itself is tagged: `{"json":"2026-…","meta":{"values":["Date"]}}`.
            if try isDecimal(tags, path: "") { try json.reviveDecimal(at: [], of: "") }
        case .object(let byPath):
            for (path, tags) in byPath {
                guard case .array(let tags) = tags else { throw Failure.malformed }
                if try isDecimal(tags, path: path) {
                    try json.reviveDecimal(at: path.split(separator: ".")[...], of: path)
                }
            }
        default:
            throw Failure.malformed
        }
        return json
    }

    private static func isDecimal(_ tags: [JSONValue], path: String) throws -> Bool {
        if tags == [["custom", "decimal"]] { return true }
        if tags == ["Date"] || tags == ["undefined"] { return false }
        throw Failure.unsupportedTransform(path: path, tag: String(decoding: try JSONValue.array(tags).serialized(), as: UTF8.self))
    }
}

private extension JSONValue {
    // shortcut: a Decimal becomes a Double, exact to 15 significant digits (the
    // columns hold 12) and the server does the sums; use Decimal when the app
    // adds up money itself.
    mutating func reviveDecimal(at steps: ArraySlice<Substring>, of path: String) throws {
        let failure = SuperJSON.Failure.unsupportedTransform(path: path, tag: "decimal")
        guard let step = steps.first else {
            guard let number = stringValue.flatMap(Double.init), number.isFinite else { throw failure }
            self = .number(number)
            return
        }
        switch self {
        case .object(var members):
            self = .null  // Lets go of the dictionary, so the write below does not copy it.
            guard members[String(step)] != nil else { throw failure }
            try members[String(step)]!.reviveDecimal(at: steps.dropFirst(), of: path)
            self = .object(members)
        case .array(var items):
            self = .null
            guard let index = Int(step), items.indices.contains(index) else { throw failure }
            try items[index].reviveDecimal(at: steps.dropFirst(), of: path)
            self = .array(items)
        default:
            throw failure
        }
    }
}
