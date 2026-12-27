import Foundation

/// `stoky/src/lib/money.ts`. The currency has no default, so that a row's own
/// (`PriceRecord.currency`) is not forgotten.
public enum Money {
    /// For what carries none, as a receipt.
    public static let defaultCurrency = "EUR"

    /// "1,19 €"
    public static func text(_ amount: Double, _ currency: String, locale: Locale = .current) -> String {
        amount.formatted(.currency(code: currency).locale(locale).rounded(rule: .toNearestOrAwayFromZero))
    }

    /// Up to four decimals: 500 g at 1,20 € is 0,0024 € a gram, not 0,00 €.
    public static func unitPrice(_ amount: Double, _ currency: String, locale: Locale = .current) -> String {
        amount.formatted(.currency(code: currency).locale(locale).precision(.fractionLength(2...4))
            .rounded(rule: .toNearestOrAwayFromZero))
    }
}
