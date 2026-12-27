import Foundation

/// `stoky/src/lib/dates.ts`.
public enum Dates {
    public enum Style: Sendable {
        /// Prose and detail rows: "6 de octubre de 2026".
        case long
        /// Tables, chart axes, compact meta: "6 oct 2026".
        case short
    }

    /// - Parameter isCalendarDay: true for an expiry date, which is a day held as
    ///   its UTC midnight: read in the phone's zone it can be the day before.
    public static func day(_ date: Date, _ style: Style, isCalendarDay: Bool = false,
                           locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var format = Date.FormatStyle(locale: locale, timeZone: isCalendarDay ? .gmt : timeZone)
            .day().month(style == .long ? .wide : .abbreviated).year()
        format.calendar = Calendar(identifier: .gregorian)
        return date.formatted(format)
    }

    /// A moment: "6 oct 2026, 9:05".
    public static func moment(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }

    /// The time of day alone: "09:05", as in "Actualizado a las 09:05".
    public static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
    }
}
