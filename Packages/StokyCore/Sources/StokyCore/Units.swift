import Foundation

/// `stoky/src/lib/inventory/units.ts`, verbatim in behaviour.
///
/// Units are free text on the server. Only the count units convert, and only
/// between themselves: a dozen is twelve units and nothing else is anything
/// else. Any other unit must equal the product's `defaultUnit` or the server
/// answers 400, so the app checks here before composing an op it would
/// otherwise queue and watch fail.
public enum Units {
    public static func countUnitSize(_ unit: String?) -> Double? {
        switch (unit ?? "").trimmingCharacters(in: .whitespaces).lowercased() {
        case "unidad", "unidades", "ud", "uds", "unit", "units": return 1
        case "docena", "docenas", "dozen", "dozens": return 12
        default: return nil
        }
    }

    public static func conversion(from: String?, to: String) -> Double? {
        let source = (from ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let target = to.trimmingCharacters(in: .whitespaces).lowercased()
        if from == to || source == target { return 1 }
        guard let a = countUnitSize(from), let b = countUnitSize(to) else { return nil }
        return a / b
    }

    /// The server stores dozens as units; mirror it so a projected total
    /// matches what the next read returns.
    public static func canonicalCount(quantity: Double, unit: String) -> (quantity: Double, unit: String) {
        countUnitSize(unit) == 12 ? (quantity * 12, "unidad") : (quantity, unit)
    }
}
