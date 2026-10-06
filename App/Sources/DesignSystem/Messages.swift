import Foundation

/// Strings, by the web's dotted keys (`inventory.lowStock`).
///
/// `Localizable.xcstrings` is generated from the Stoky repository's
/// `messages/*.json` by `scripts/sync-messages.ts`, which turns ICU named
/// arguments into positional `%N$@` and records the order per key in
/// `MessageArguments.json`. This maps a call by name back onto that order,
/// so a screen says `Messages.text("dashboard.restockLow", ["quantity": 2,
/// "unit": "ud", "minimum": 3])` and never learns the positions.
enum Messages {
    private static let argumentOrder: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "MessageArguments", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let order = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return order
    }()

    static func text(_ key: String) -> String {
        String(localized: String.LocalizationValue(key))
    }

    /// `count` feeds the plural variation and is passed as an integer; every
    /// other argument is formatted as `%@`.
    static func text(_ key: String, _ arguments: [String: any CustomStringConvertible]) -> String {
        let format = String(localized: String.LocalizationValue(key))
        let order = argumentOrder[key] ?? arguments.keys.sorted()
        let values: [any CVarArg] = order.map { name in
            if let int = arguments[name] as? Int { return int }
            if let double = arguments[name] as? Double, double == double.rounded() { return Int(double) }
            return arguments[name]?.description ?? ""
        }
        return String(format: format, locale: .current, arguments: values)
    }
}
