import Foundation

/// `stoky/src/lib/stock/low-stock.ts` and the tone rule of
/// `StockStatus.tsx`. One answer to "what state is this stock in", so four
/// screens cannot each derive their own (ISSUES UI-11).
public enum Stock {
    public static func isLow(total: Double, minStock: Double?) -> Bool {
        guard let minStock else { return false }
        return total < minStock
    }

    public static func needsRestock(total: Double, minStock: Double?) -> Bool {
        total <= 0 || isLow(total: total, minStock: minStock)
    }

    /// Whether what is already on the list still leaves the product short.
    public static func needsMoreOnList(total: Double, onList: Double, minStock: Double?) -> Bool {
        isLow(total: total + onList, minStock: minStock)
    }

    /// The badge every stock row wears. `ok` is never tinted on the row;
    /// `warn` and `danger` always come with the word (the web's `docs/DECISIONS.md`, ACCESSIBILITY).
    public enum State: String, Sendable {
        case ok, low, empty

        public var tone: Tone {
            switch self {
            case .ok: return .ok
            case .low: return .warn
            case .empty: return .danger
            }
        }
    }

    public static func state(total: Double, isLow: Bool) -> State {
        if total <= 0 { return .empty }
        if isLow { return .low }
        return .ok
    }
}

/// The badge tones of `src/components/ui/badge.tsx`: `ok`/`warn`/`danger`
/// are reserved for state; anything that is not a state is `neutral`.
public enum Tone: String, Sendable {
    case neutral, ok, warn, danger
}

/// `stoky/src/lib/inventory/batches.ts` and `expiryTone` in `ExpiryStatus.tsx`.
/// An expiry is a calendar day, held as that day's UTC midnight. The server
/// sends its batches already measured (`DatedBatch`); measure only what has
/// just a date, as `product.getById`'s do.
public enum Expiry {
    /// `EXPIRING_SOON_DAYS`: today and the next three, the kitchen's "Usar ya".
    public static let soonDays = 3

    /// - Parameter days: whole calendar days. 0 today, negative once past.
    public static func tone(days: Int) -> Tone {
        if days < 0 { return .danger }
        return days <= soonDays ? .warn : .neutral
    }

    public static func daysUntil(_ expiry: Date, now: Date = Date()) -> Int {
        // The household's calendar, which is Madrid's: the schema has no zone.
        var household = Calendar(identifier: .gregorian)
        household.timeZone = TimeZone(identifier: "Europe/Madrid")!
        var stored = Calendar(identifier: .gregorian)
        stored.timeZone = .gmt
        let today = stored.date(from: household.dateComponents([.year, .month, .day], from: now))!
        return stored.dateComponents([.day], from: today, to: stored.startOfDay(for: expiry)).day!
    }
}
