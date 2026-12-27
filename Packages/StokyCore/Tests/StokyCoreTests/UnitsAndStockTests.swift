import Foundation
import XCTest
@testable import StokyCore

final class UnitsAndStockTests: XCTestCase {
    func testCountUnits() {
        XCTAssertEqual(Units.countUnitSize(" Docena "), 12)
        XCTAssertEqual(Units.countUnitSize("uds"), 1)
        XCTAssertNil(Units.countUnitSize("kg"))
        XCTAssertNil(Units.countUnitSize(nil))
    }

    func testConversion() {
        XCTAssertEqual(Units.conversion(from: "docena", to: "unidad"), 12)
        XCTAssertEqual(Units.conversion(from: "unidad", to: "dozen"), 1.0 / 12)
        XCTAssertEqual(Units.conversion(from: "KG", to: "kg"), 1)
        XCTAssertNil(Units.conversion(from: "kg", to: "unidad"))
    }

    func testCanonicalCountTurnsDozensIntoUnits() {
        XCTAssertEqual(Units.canonicalCount(quantity: 2, unit: "docenas").quantity, 24)
        XCTAssertEqual(Units.canonicalCount(quantity: 2, unit: "docenas").unit, "unidad")
        XCTAssertEqual(Units.canonicalCount(quantity: 2, unit: "kg").unit, "kg")
    }

    func testLowStock() {
        XCTAssertTrue(Stock.isLow(total: 1, minStock: 2))
        XCTAssertFalse(Stock.isLow(total: 2, minStock: 2), "equal to the minimum is not low")
        XCTAssertFalse(Stock.isLow(total: 0, minStock: nil))
        XCTAssertTrue(Stock.needsRestock(total: 0, minStock: nil))
        XCTAssertTrue(Stock.needsMoreOnList(total: 1, onList: 0, minStock: 2))
        XCTAssertFalse(Stock.needsMoreOnList(total: 1, onList: 1, minStock: 2))
    }

    func testStateAndTone() {
        XCTAssertEqual(Stock.state(total: 0, isLow: true), .empty)
        XCTAssertEqual(Stock.state(total: 1, isLow: true), .low)
        XCTAssertEqual(Stock.state(total: 5, isLow: false), .ok)
        XCTAssertEqual(Stock.State.empty.tone, .danger)
        XCTAssertEqual(Stock.State.low.tone, .warn)
        XCTAssertEqual(Stock.State.ok.tone, .ok)
    }

    /// `ExpiryStatus.test.tsx`: today is not expired, it is the last good day.
    func testExpiryTone() {
        XCTAssertEqual([-30, -1, 0, 3, 4].map(Expiry.tone), [.danger, .danger, .warn, .warn, .neutral])
    }

    func testDaysUntilExpiryAreMadridsCalendarDays() throws {
        func date(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }
        let sixth = try date("2026-10-06T00:00:00Z")
        // Madrid is two hours ahead: 22:30 on the 5th is already the 6th there.
        XCTAssertEqual(Expiry.daysUntil(sixth, now: try date("2026-10-05T21:30:00Z")), 1)
        XCTAssertEqual(Expiry.daysUntil(sixth, now: try date("2026-10-05T22:30:00Z")), 0)
        XCTAssertEqual(Expiry.daysUntil(sixth, now: try date("2026-10-06T21:59:00Z")), 0)
        XCTAssertEqual(Expiry.daysUntil(sixth, now: try date("2026-10-06T22:00:00Z")), -1)
        // Over the change of clocks, 25 October.
        XCTAssertEqual(Expiry.daysUntil(try date("2026-11-01T00:00:00Z"), now: try date("2026-10-20T10:00:00Z")), 12)
    }
}
