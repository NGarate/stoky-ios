import Foundation

/// The superjson envelope tRPC puts around every input and output.
///
/// Stoky's router is created with `transformer: superjson`
/// (`stoky/src/server/trpc/trpc.ts`), so the wire never carries a bare JSON
/// value: it carries `{"json": <value>, "meta": {"values": {<path>: [<tag>]}}}`.
/// Two tags matter to this client and only two are accepted:
///
/// - `Date` — the value at the path is an ISO string that Zod's `z.date()`
///   will refuse unless the tag says to revive it. Four inputs carry one
///   (`expirationDate` on the three stock movements, `purchaseDate` on the
///   receipt upload); every Prisma row has `createdAt`.
/// - `undefined` — the value at the path is `null` standing in for a key the
///   server deleted (`product.list` blanks `stockEntries` this way). Decoding
///   it as an absent optional is exactly right.
///
/// Anything else (`bigint`, `map`, `set`, `regexp`, custom Prisma `Decimal`)
/// would decode silently wrong, so it is refused loudly instead. The schema
/// has no such field today; the refusal is for the day it grows one.
public enum SuperJSON {
    public struct Envelope: Equatable, Sendable {
        public var json: JSONValue
        public var meta: JSONValue?

        public init(json: JSONValue, meta: JSONValue? = nil) {
            self.json = json
            self.meta = meta
        }

        public var asJSON: JSONValue {
            var members: [String: JSONValue] = ["json": json]
            if let meta { members["meta"] = meta }
            return .object(members)
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// A `meta.values` tag this client does not know how to revive.
        case unsupportedTransform(path: String, tag: String)
        /// The envelope has no `json` member.
        case malformed
    }

    static let supportedTags: Set<String> = ["Date", "undefined"]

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
        for key in present { values[key] = .array([.string("Date")]) }
        return Envelope(json: json, meta: .object(["values": .object(values)]))
    }

    /// Unwraps an envelope, refusing one whose meta we could not honour.
    public static func unwrap(_ envelope: JSONValue) throws -> JSONValue {
        guard let json = envelope["json"] else { throw Failure.malformed }
        try checkTags(in: envelope["meta"])
        return json
    }

    static func checkTags(in meta: JSONValue?) throws {
        guard let values = meta?["values"] else { return }
        switch values {
        case .array(let tags):
            // The root itself is tagged: `{"json":"2026-…","meta":{"values":["Date"]}}`.
            try checkTagList(tags, path: "")
        case .object(let byPath):
            for (path, tags) in byPath {
                guard case .array(let list) = tags else {
                    throw Failure.unsupportedTransform(path: path, tag: "\(tags)")
                }
                try checkTagList(list, path: path)
            }
        default:
            return
        }
    }

    private static func checkTagList(_ tags: [JSONValue], path: String) throws {
        for tag in tags {
            switch tag {
            case .string(let name) where supportedTags.contains(name):
                continue
            case .string(let name):
                throw Failure.unsupportedTransform(path: path, tag: name)
            case .array(let custom):
                // `[["custom","Decimal"]]` is how superjson names a registered class.
                let name = custom.compactMap(\.stringValue).joined(separator: ":")
                throw Failure.unsupportedTransform(path: path, tag: name)
            default:
                throw Failure.unsupportedTransform(path: path, tag: "\(tag)")
            }
        }
    }
}
