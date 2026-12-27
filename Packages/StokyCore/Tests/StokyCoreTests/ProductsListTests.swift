import Testing
@testable import StokyCore

struct ProductsListTests {
    @Test func theStateIsTheOneOfItsOwnFigures() {
        #expect(Stock.state(total: 0, minStock: nil) == .empty)
        #expect(Stock.state(total: 0, minStock: 2) == .empty)
        #expect(Stock.state(total: 1, minStock: 2) == .low)
        #expect(Stock.state(total: 2, minStock: 2) == .ok)
    }
}
