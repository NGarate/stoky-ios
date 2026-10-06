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
}
