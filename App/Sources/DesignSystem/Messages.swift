import Foundation

/// The app's strings, by key and with named arguments, as the web asks for
/// them. The catalogues hold the web's ICU text as written; this reads the
/// part of ICU that text uses, which `scripts/sync-messages.ts` enforces.
nonisolated enum Messages {
    typealias Arguments = [String: any CustomStringConvertible]

    /// A string of the web's, by its key in `messages/es.json`:
    /// `Messages.text("receipts.itemCount", ["count": 3])`.
    static func text(_ key: String, _ arguments: Arguments = [:]) -> String {
        format(Bundle.main.localizedString(forKey: key, value: nil, table: nil), arguments)
    }

    /// A string the web does not have, from `AppOnly.xcstrings`.
    static func app(_ key: String, _ arguments: Arguments = [:]) -> String {
        format(Bundle.main.localizedString(forKey: key, value: nil, table: "AppOnly"), arguments)
    }

    /// An argument that is missing stays visible as `{name}`; nothing traps.
    static func format(_ message: String, _ arguments: Arguments) -> String {
        expand(message[...], arguments, number: nil)
    }

    /// `number` is what `#` stands for: the value of the plural around this text.
    private static func expand(_ text: Substring, _ arguments: Arguments, number: String?) -> String {
        var output = ""
        var rest = text
        while let character = rest.first {
            if character == "{", let block = takeBlock(&rest) {
                output += value(of: block, arguments, number: number)
            } else {
                rest.removeFirst()
                if character == "#", let number { output += number } else { output.append(character) }
            }
        }
        return output
    }

    /// `name`, `name, plural, one {…} other {…}` or `name, select, a {…} other {…}`.
    private static func value(of block: Substring, _ arguments: Arguments, number: String?) -> String {
        let parts = block.split(separator: ",", maxSplits: 2)
        let name = parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let value = arguments[name]?.description
        guard parts.count == 3 else { return value ?? "{\(block)}" }

        var forms: [String: Substring] = [:]
        var rest = parts[2]
        while let brace = rest.firstIndex(of: "{") {
            let selector = rest[..<brace].trimmingCharacters(in: .whitespaces)
            rest = rest[brace...]
            guard let form = takeBlock(&rest) else { break }
            forms[selector] = form
        }

        let isPlural = parts[1].trimmingCharacters(in: .whitespaces) == "plural"
        let count = isPlural ? value.flatMap { Decimal(string: $0) } : nil
        // Spanish and English agree: `one` is exactly 1.
        let form = count.flatMap { forms["=\($0)"] ?? ($0 == 1 ? forms["one"] : nil) }
            ?? value.flatMap { forms[$0] }
            ?? forms["other"]
        return expand(form ?? "", arguments, number: count?.formatted() ?? number)
    }

    /// Takes a balanced `{…}` off the front of `text` and returns its inside.
    private static func takeBlock(_ text: inout Substring) -> Substring? {
        var depth = 0
        for index in text.indices {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" { depth -= 1 }
            if depth == 0 {
                let inside = text[text.index(after: text.startIndex)..<index]
                text = text[text.index(after: index)...]
                return inside
            }
        }
        return nil
    }
}
