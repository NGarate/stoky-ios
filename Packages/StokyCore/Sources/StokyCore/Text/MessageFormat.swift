import Foundation

/// The part of ICU the web's messages use, which `scripts/sync-messages.ts`
/// enforces.
public enum MessageFormat {
    public typealias Arguments = [String: any CustomStringConvertible]

    /// An argument that is missing stays visible as `{name}`; nothing traps.
    public static func format(_ message: String, _ arguments: Arguments) -> String {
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
        // A `Double` calls two "2.0"; the web's formatter says "2".
        let value = arguments[name].map { ($0 as? Double).map(Quantity.number) ?? $0.description }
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
