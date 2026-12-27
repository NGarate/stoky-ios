import Foundation
import StokyAPI

/// What applying a receipt did (`src/app/(dashboard)/receipts/[id]/applied/page.tsx`).
extension AppliedSummary {
    /// The date and the total, or that there is none.
    public func dateText(_ text: Quantity.Translate, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        receipt.purchaseDate.map { Dates.day($0, .long, isCalendarDay: true, locale: locale, timeZone: timeZone) }
            ?? text("receipts.applied.dateUnknown", [:])
    }

    public func totalText(_ text: Quantity.Translate, locale: Locale = .current) -> String {
        totalAmount.map { Money.text($0, Money.defaultCurrency, locale: locale) } ?? text("receipts.applied.totalUnknown", [:])
    }
}

/// One line that was applied.
extension ReceiptItem {
    /// The reading can leave any of them empty, not only absent.
    public func appliedName(_ text: Quantity.Translate) -> String {
        [matchedProduct?.name, parsedName, rawText].compactMap(\.self).first { !$0.isEmpty }
            ?? text("receipts.applied.itemFallbackName", [:])
    }

    /// Nil for a line that carries no stock entry.
    public func appliedAmount(_ text: Quantity.Translate) -> String? {
        stockEntry.map { Quantity.text($0.quantity, $0.unit, text) }
    }

    public func appliedPrice(_ text: Quantity.Translate, locale: Locale = .current) -> String {
        guard let price = priceRecord else { return text("receipts.applied.itemPriceNone", [:]) }
        return text("receipts.applied.itemPrice", ["price": Money.text(price.price, price.currency, locale: locale)])
    }
}
