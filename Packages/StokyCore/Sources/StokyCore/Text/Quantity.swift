/// `stoky/src/lib/inventory/quantity.ts`: how an amount and its unit are
/// written. A count unit is stored as a token ("unit", "ud") and becomes a word
/// here; any other is what a person typed, and is shown as typed.
///
/// `translate` is the app's `Messages.text`.
public enum Quantity {
    public typealias Translate = (_ key: String, _ arguments: MessageFormat.Arguments) -> String

    /// "24 unidades", "1 unidad", "1.5 kg".
    public static func text(_ quantity: Double, _ unit: String?, _ translate: Translate) -> String {
        let word = self.unit(unit, count: quantity, translate)
        return word.isEmpty ? number(quantity) : "\(number(quantity)) \(word)"
    }

    /// The word alone, for a sentence that has its own number. For a unit named
    /// as a scale ("en unidades"), a count of 2.
    public static func unit(_ unit: String?, count: Double, _ translate: Translate) -> String {
        guard let unit, Units.countUnitSize(unit) == 1 else { return unit ?? "" }
        return translate("common.unitCount", ["count": number(count)])
    }

    /// The number as the web prints it: with a point, in Spanish too, and
    /// without the ".0" a `Double` describes itself with. Every amount that goes
    /// into a message goes through here.
    public static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : "\(value)"
    }
}
