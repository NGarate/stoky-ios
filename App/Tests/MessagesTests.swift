import Testing
@testable import Stoky

/// The scheme runs these in Spanish.
struct MessagesTests {
    @Test func bundleHoldsTheCatalogues() {
        #expect(Messages.text("inventory.lowStock") == "Queda poco")
        #expect(Messages.app("setup.address") == "Tu servidor")
    }

    @Test func bundledPlural() {
        #expect(Messages.text("receipts.itemCount", ["count": 1]) == "1 producto")
        #expect(Messages.text("receipts.itemCount", ["count": 3]) == "3 productos")
    }

    @Test func bundledNamedArguments() {
        #expect(Messages.text("dashboard.restockLow", ["minimum": 3, "quantity": 2, "unit": "kg"]) == "Quedan 2 kg (mínimo 3)")
    }
}
