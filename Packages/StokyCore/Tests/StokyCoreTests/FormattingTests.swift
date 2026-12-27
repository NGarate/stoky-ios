import Foundation
import Testing
@testable import StokyCore

private let es = Locale(identifier: "es_ES")
private let en = Locale(identifier: "en_US")

/// `stoky/src/__tests__/unit/quantity.test.ts`
struct QuantityTests {
    func spanish(_ key: String, _ arguments: MessageFormat.Arguments) -> String {
        #expect(key == "common.unitCount")
        return MessageFormat.format("{count, plural, one {unidad} other {unidades}}", arguments)
    }

    @Test func aStoredCountUnitIsAWord() {
        #expect(Quantity.text(24, "unit", spanish) == "24 unidades")
        #expect(Quantity.text(1, "unit", spanish) == "1 unidad")
        #expect(Quantity.text(0, "unit", spanish) == "0 unidades")
        for stored in ["unit", "units", "unidad", "unidades", "ud", "uds", " Unidad "] {
            #expect(Quantity.text(2, stored, spanish) == "2 unidades")
        }
    }

    @Test func aTypedUnitIsAsTyped() {
        #expect(Quantity.text(1.5, "kg", spanish) == "1.5 kg")
        #expect(Quantity.text(2, "paquete", spanish) == "2 paquete")
        #expect(Quantity.text(3, nil, spanish) == "3")
        #expect(Quantity.unit("", count: 3, spanish) == "")
    }

    @Test func numbersAreWrittenAsTheWebWritesThem() {
        #expect([0, -0.0, 2, -3, 0.125, 999_999_999.999].map(Quantity.number) == ["0", "0", "2", "-3", "0.125", "999999999.999"])
        #expect(Quantity.number(1e15) == "1000000000000000")
        #expect(Quantity.number(1e300) == "1e+300")
    }
}

/// Every expectation here is what `Intl` answers in `src/lib/money.ts`.
struct MoneyTests {
    @Test func moneyIsWrittenAsTheReaderWritesIt() {
        #expect(Money.text(1.19, "EUR", locale: es) == "1,19\u{a0}€")
        #expect(Money.text(1.19, "EUR", locale: en) == "€1.19")
        #expect(Money.text(1234.5, "EUR", locale: es) == "1234,50\u{a0}€")
        #expect(Money.text(12345.5, "EUR", locale: es) == "12.345,50\u{a0}€")
        #expect(Money.text(0.125, "EUR", locale: es) == "0,13\u{a0}€")
    }

    @Test func aUnitPriceHasTwoToFourDecimals() {
        #expect(Money.unitPrice(0.0024, "EUR", locale: es) == "0,0024\u{a0}€")
        #expect(Money.unitPrice(1.2, "EUR", locale: es) == "1,20\u{a0}€")
        #expect(Money.unitPrice(0.89, "EUR", locale: en) == "€0.89")
        #expect(Money.unitPrice(1.0 / 3, "EUR", locale: es) == "0,3333\u{a0}€")
        #expect(Money.unitPrice(0.00125, "EUR", locale: es) == "0,0013\u{a0}€")
    }

    @Test func aCurrencyThatIsNoneStillShowsTheAmount() {
        #expect(Money.text(2, "euros", locale: es).contains("2"))
    }
}

/// `stoky/src/__tests__/unit/dates.test.ts`
struct DatesTests {
    let newYork = TimeZone(identifier: "America/New_York")!

    @Test func theTwoStyles() throws {
        let noon = try #require(ISO8601DateFormatter().date(from: "2026-10-06T12:00:00Z"))
        #expect(Dates.day(noon, .long, locale: es, timeZone: .gmt) == "6 de octubre de 2026")
        #expect(Dates.day(noon, .long, locale: en, timeZone: .gmt) == "October 6, 2026")
        #expect(Dates.day(noon, .short, locale: es, timeZone: .gmt) == "6 oct 2026")
        #expect(Dates.day(noon, .short, locale: en, timeZone: .gmt) == "Oct 6, 2026")
    }

    @Test func aCalendarDayStaysOnItsDay() throws {
        let expiry = try #require(ISO8601DateFormatter().date(from: "2026-10-06T00:00:00Z"))
        #expect(Dates.day(expiry, .long, locale: es, timeZone: newYork) == "5 de octubre de 2026")
        #expect(Dates.day(expiry, .long, isCalendarDay: true, locale: es, timeZone: newYork) == "6 de octubre de 2026")
    }

    @Test func aTimeAndAMoment() throws {
        let at = try #require(ISO8601DateFormatter().date(from: "2026-10-06T09:05:00Z"))
        #expect(Dates.time(at, locale: es, timeZone: .gmt) == "09:05")
        #expect(Dates.moment(at, locale: es, timeZone: .gmt) == "6 oct 2026, 9:05")
    }
}
