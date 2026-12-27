import XCTest
import StokyAPI
@testable import StokyCore

final class ProjectionTests: XCTestCase {
    func testProjectionAppliesAddsAndConsumesInUnits() {
        let add = QueuedOperation(path: "inventory.addStock", input: ["productId": "p", "quantity": 1, "unit": "docena"],
                                  householdId: "h1", labelKey: "x")
        let consume = QueuedOperation(path: "inventory.consumeStock", input: ["productId": "p", "quantity": 1, "unit": "unidad"],
                                      householdId: "h1", labelKey: "x")
        let totals = Projection.stockTotals(["p": 2], pending: [add, consume])
        XCTAssertEqual(totals["p"], 2 + 12 - 1)
        XCTAssertEqual(Projection.pendingProductIds([add]), ["p"])
    }
}
