import Foundation
import StokyAPI

/// How far a receipt has got: `src/components/receipt/ReceiptStatus.tsx`.
extension ReceiptStatus {
    /// In order. `failed` is not on the way to anywhere.
    public static let steps: [ReceiptStatus] = [.uploading, .processing, .parsed, .needsReview, .confirmed, .applied]

    /// From 1.
    public var step: Int? { Self.steps.firstIndex(of: self).map { $0 + 1 } }

    public var labelKey: String { "receipts.status.\(rawValue.lowercased())" }
    public var stepKey: String { "receipts.steps.\(rawValue.lowercased())" }

    public var tone: Tone {
        switch self {
        case .uploading, .processing, .parsed: .neutral
        case .needsReview: .warn
        case .confirmed, .applied: .ok
        case .failed: .danger
        }
    }

    /// The badge's words.
    /// - Parameter progress: lines matched of lines read. While the photo is
    ///   being read there are none, and "(0/0)" says nothing.
    public func label(_ progress: ReceiptStatusReport.Progress? = nil, _ text: Quantity.Translate) -> String {
        let words = text(labelKey, [:])
        guard let progress, progress.total > 0, self != .applied else { return words }
        return "\(words) (\(progress.processed)/\(progress.total))"
    }

    public enum Destination: Sendable {
        case review, applied
        /// Still being read: the screen that follows it.
        case wait
    }

    /// Where a row of Tickets goes (`receiptHref` in
    /// `src/app/(dashboard)/receipts/page.tsx`). A failed one too: its lines can
    /// be typed from the photograph there.
    public var destination: Destination {
        switch self {
        case .needsReview, .confirmed, .failed: .review
        case .applied: .applied
        case .uploading, .processing, .parsed: .wait
        }
    }
}

/// A row of Tickets.
public struct ReceiptsRow {
    public struct Detail: Equatable {
        public let label: String
        public let value: String
    }

    public let title: String
    public let details: [Detail]

    public init(_ receipt: Receipt, _ text: Quantity.Translate, locale: Locale = .current, timeZone: TimeZone = .current) {
        title = receiptStoreName(receipt.store, text)
        // The label follows the data: the day it was uploaded is not the day
        // of the shopping.
        var details = if let bought = receipt.purchaseDate {
            [Detail(label: text("receipts.purchaseDate", [:]),
                    value: Dates.day(bought, .long, isCalendarDay: true, locale: locale, timeZone: timeZone))]
        } else {
            [Detail(label: text("receipts.uploadedAt", [:]),
                    value: Dates.day(receipt.createdAt, .long, locale: locale, timeZone: timeZone))]
        }
        if let total = receipt.totalAmount {
            details.append(Detail(label: text("receipts.totalAmount", [:]),
                                  value: Money.text(total, Money.defaultCurrency, locale: locale)))
        }
        if let count = receipt.count?.items, count > 0 {
            details.append(Detail(label: text("receipts.items", [:]), value: text("receipts.itemCount", ["count": count])))
        }
        self.details = details
    }
}

func receiptStoreName(_ store: Store?, _ text: Quantity.Translate) -> String {
    store.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? text("receipts.storeUnknown", [:])
}
