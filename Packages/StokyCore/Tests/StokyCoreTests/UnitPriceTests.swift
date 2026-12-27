import Testing
import StokyAPI
@testable import StokyCore

/// `stoky/src/__tests__/unit/unit-price.test.ts`
struct UnitPriceTests {
    func record(_ id: String, _ price: Double, _ quantity: Double, _ unit: String = "unidad") throws -> PriceRecord {
        var record = try #require(captured(Procedures.Price.getHistory).first)
        (record.id, record.price, record.quantity, record.unit, record.unitPrice) = (id, price, quantity, unit, nil)
        return record
    }

    @Test func theTotalIsDividedByTheQuantityExactly() {
        #expect(UnitPrice.of(price: 5.34, quantity: 6) == 0.89)
        #expect(UnitPrice.of(price: 0.99, quantity: 1) == 0.99)
        #expect(UnitPrice.of(price: 1, quantity: 3) == 1.0 / 3)
    }

    @Test func aQuantityThatIsNotPositiveHasNone() {
        #expect(UnitPrice.of(price: 1, quantity: 0) == nil)
        #expect(UnitPrice.of(price: 1, quantity: -2) == nil)
    }

    @Test func recordsWithoutOneAreLeftOut() throws {
        let rows = try UnitPrice.priced([record("pack", 5.34, 6), record("broken", 1, 0)])
        #expect(rows.map(\.id) == ["pack"])
        #expect(rows.map(\.unitPrice) == [0.89])
    }

    @Test func recordsAreStatedInOneUnit() throws {
        let rows = try UnitPrice.records([record("dozen", 9.6, 1, "docena"), record("single", 0.99, 1, "Unidad"),
                                          record("tenth", 1, 0.1, "docena")], in: "unidad")
        #expect(rows.map(\.id) == ["dozen", "single", "tenth"])
        #expect(rows.map(\.quantity) == [12, 1, 1.2])
        #expect(rows.allSatisfy { $0.unit == "unidad" })
        #expect(rows.map(\.price) == [9.6, 0.99, 1])
        #expect(UnitPrice.priced(rows).prefix(2).map(\.unitPrice) == [0.8, 0.99])
    }

    @Test func aUnitThatDoesNotConvertIsLeftOut() throws {
        let rows = try UnitPrice.records([record("grams", 1, 500, "g"), record("kilo", 2, 1, "kg")], in: "kg")
        #expect(rows.map(\.id) == ["kilo"])
    }
}
