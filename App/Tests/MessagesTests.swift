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

struct MessageFormatTests {
    @Test func pluralPicksExactThenOneThenOther() {
        let message = "{n, plural, =0 {nada} one {# cosa} other {# cosas en {days} días}}."
        #expect(Messages.format(message, ["n": 0]) == "nada.")
        #expect(Messages.format(message, ["n": 1.0]) == "1 cosa.")
        #expect(Messages.format(message, ["n": 2, "days": 7]) == "2 cosas en 7 días.")
    }

    @Test func selectPicksByValue() {
        let message = "{scope, select, all {todas} other {esta}} #"
        #expect(Messages.format(message, ["scope": "all"]) == "todas #")
        #expect(Messages.format(message, ["scope": "x"]) == "esta #")
    }

    @Test func wrongOrMissingArgumentsNeverTrap() {
        #expect(Messages.format("{a} y {b}", ["a": "{b} %@ 100%", "c": 1]) == "{b} %@ 100% y {b}")
        #expect(Messages.format("{n, plural, one {uno} other {varios}}", [:]) == "varios")
        #expect(Messages.format("{n, plural, one {uno} other {varios}}", ["n": "dos"]) == "varios")
        #expect(Messages.format("abierta {n, plural", ["n": 1]) == "abierta {n, plural")
    }
}
