import Testing
@testable import StokyCore

struct MessageFormatTests {
    @Test func pluralPicksExactThenOneThenOther() {
        let message = "{n, plural, =0 {nada} one {# cosa} other {# cosas en {days} días}}."
        #expect(MessageFormat.format(message, ["n": 0]) == "nada.")
        #expect(MessageFormat.format(message, ["n": 1.0]) == "1 cosa.")
        #expect(MessageFormat.format(message, ["n": 2, "days": 7]) == "2 cosas en 7 días.")
    }

    @Test func selectPicksByValue() {
        let message = "{scope, select, all {todas} other {esta}} #"
        #expect(MessageFormat.format(message, ["scope": "all"]) == "todas #")
        #expect(MessageFormat.format(message, ["scope": "x"]) == "esta #")
    }

    /// What `intl-messageformat` prints for the same numbers.
    @Test func aDoubleIsWrittenAsTheWebWritesIt() {
        #expect(MessageFormat.format("{a} de {b} {unit}", ["a": 2.0, "b": 1.5, "unit": "kg"]) == "2 de 1.5 kg")
        #expect(MessageFormat.format("{n, plural, =2 {par} one {#} other {# de {n}}}", ["n": 2.0]) == "par")
        #expect(MessageFormat.format("{n, plural, one {#} other {# de {n}}}", ["n": 3.0]) == "3 de 3")
        #expect(MessageFormat.format("{n}", ["n": "2.0"]) == "2.0", "text is as given")
    }

    @Test func wrongOrMissingArgumentsNeverTrap() {
        #expect(MessageFormat.format("{a} y {b}", ["a": "{b} %@ 100%", "c": 1]) == "{b} %@ 100% y {b}")
        #expect(MessageFormat.format("{n, plural, one {uno} other {varios}}", [:]) == "varios")
        #expect(MessageFormat.format("{n, plural, one {uno} other {varios}}", ["n": "dos"]) == "varios")
        #expect(MessageFormat.format("abierta {n, plural", ["n": 1]) == "abierta {n, plural")
    }
}

struct SuggestionsTests {
    @Test func suggestionsIgnoreAccentsAndCase() {
        let brands = ["Café Ñandú", "Hacendado", "hacendado", " ", "Lácteos"]
        #expect(Suggestions.matching(brands, typed: " NANDU") == ["Café Ñandú"])
        #expect(Suggestions.matching(brands, typed: "lacteos") == ["Lácteos"])
        #expect(Suggestions.matching(brands, typed: "") == ["Café Ñandú", "Hacendado", "Lácteos"])
        #expect(Suggestions.matching(brands, typed: "Lidl").isEmpty)
        #expect(Suggestions.matching((0..<60).map { "Marca \($0)" }, typed: "marca").count == 50)
    }
}
