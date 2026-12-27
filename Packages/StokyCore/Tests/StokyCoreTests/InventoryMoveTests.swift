import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// The key alone, and the arguments after it.
private func keys(_ key: String, _ arguments: MessageFormat.Arguments) -> String {
    ([key] + arguments.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: " ")
}

@MainActor
struct InventoryMoveFormTests {
    private func form(adds: Bool = true, unit: String = "L", _ fill: (inout InventoryMoveForm) -> Void = { _ in }) -> InventoryMoveForm {
        var form = InventoryMoveForm(adds: adds)
        form.product = milk(unit: unit)
        form.quantity = "2"
        fill(&form)
        return form
    }

    private func refused(_ form: InventoryMoveForm, available: Double? = nil) -> [InventoryMoveForm.Field: String] {
        form.errors(available: available).mapValues(\.key)
    }

    @Test func anEmptyFormNeedsAProductAnAmountAndAUnit() {
        #expect(refused(InventoryMoveForm(adds: true)) == [
            .product: "inventory.add.errorProductRequired", .quantity: "inventory.add.errorQuantityRequired",
            .unit: "inventory.add.errorUnitRequired"])
        #expect(refused(InventoryMoveForm(adds: false))[.product] == "inventory.consume.errorProductRequired")
    }

    @Test(arguments: ["", " ", "0", "-1", "uno", "0,0004", "inf", "nan"])
    func anAmountIsANumberAboveZero(_ typed: String) throws {
        #expect(refused(form { $0.quantity = typed }) == [.quantity: "inventory.add.errorQuantityRequired"])
    }

    /// A hand scanner types a code into whatever has the focus.
    @Test func aCodeIsNotAnAmount() throws {
        #expect(refused(form { $0.quantity = "8480000100000" }) == [.quantity: "inventory.tooLarge"])
    }

    @Test func aCommaIsADecimalMark() throws {
        let form = form { $0.quantity = " 1,5 "; $0.price = "3,456"; $0.storeId = "s1" }
        #expect(refused(form).isEmpty)
        let sent = form.addition(of: form.product!)
        #expect(sent.quantity == 1.5)
        #expect(sent.price == 3.46)
    }

    @Test func theUnitIsTheProductsUntilAnotherIsTyped() throws {
        var form = form()
        #expect(form.unit == "L")
        // A field that is only focused writes back what it shows.
        form.unit = "L"
        form.product = milk(unit: "kg")
        #expect(form.unit == "kg")
        form.unit = "docena"
        form.product = milk(unit: "unit")
        #expect(form.unit == "docena")
    }

    @Test func aUnitThatDoesNotConvertIsRefusedNamingTheProducts() throws {
        let error = try #require(form(unit: "unit") { $0.unit = "kg" }.errors(available: nil)[.unit])
        #expect(error.key == "inventory.add.errorUnitMismatch")
        // As a scale: "en unidades".
        #expect(error.arguments(keys)["unit"] == "common.unitCount count=2")
        #expect(refused(form(unit: "unit") { $0.unit = " Docena " }).isEmpty)
        #expect(refused(form { $0.unit = "  " }) == [.unit: "inventory.add.errorUnitRequired"])
    }

    @Test func aPriceNeedsAStoreAndIsAboveZero() throws {
        #expect(refused(form { $0.price = "3.5" }) == [.store: "inventory.add.errorPriceNeedsStore"])
        #expect(refused(form { $0.price = "0"; $0.storeId = "s1" }) == [.price: "inventory.add.errorPriceInvalid"])
        #expect(refused(form { $0.price = "gratis" }) == [.price: "inventory.add.errorPriceInvalid"])
        #expect(refused(form { $0.price = "2000000"; $0.storeId = "s1" }) == [.price: "inventory.tooLarge"])
        #expect(refused(form { $0.price = "3.5"; $0.storeId = "s1" }).isEmpty)
    }

    @Test func noMoreIsUsedThanThereIs() throws {
        #expect(refused(form(adds: false), available: 2).isEmpty)
        #expect(refused(form(adds: false), available: nil).isEmpty)
        #expect(refused(form(adds: true), available: 0).isEmpty)
        let error = try #require(form(adds: false).errors(available: 1.5)[.quantity])
        #expect(error.key == "inventory.consume.errorNotEnoughStock")
        #expect(error.arguments(keys)["available"] == "1.5")
        // Two dozen are 24 of what is counted in units.
        #expect(refused(form(adds: false, unit: "unit") { $0.unit = "docena" }, available: 23)
            == [.quantity: "inventory.consume.errorNotEnoughStock"])
        #expect(refused(form(adds: false, unit: "unit") { $0.unit = "docena" }, available: 24).isEmpty)
    }

    @Test func aNoteTheServerWouldCutIsRefused() throws {
        #expect(refused(form { $0.note = String(repeating: "a", count: 1000) }).isEmpty)
        #expect(refused(form { $0.note = String(repeating: "a", count: 1001) }) == [.note: "inventory.noteTooLong"])
    }

    /// `AddStockLayers.test.tsx`, "leaves unprovided stock details blank".
    @Test func whatIsNotSaidIsNotSent() throws {
        let form = form { $0.note = "  " }
        #expect(try JSONValue.parse(JSONEncoder().encode(form.addition(of: form.product!)))
            == .object(["productId": "p1", "quantity": 2, "unit": "L"]))
    }

    /// One deleted before the queue is sent would refuse the whole addition.
    @Test func aStoreIsSentOnlyWithAPrice() throws {
        let form = form { $0.storeId = "s1"; $0.locationId = "l1"; $0.note = " oferta " }
        let sent = form.addition(of: form.product!)
        #expect(sent.storeId == nil)
        #expect(sent.locationId == "l1")
        #expect(sent.note == "oferta")
        let priced = self.form { $0.storeId = "s1"; $0.price = "3.5" }
        #expect(priced.addition(of: priced.product!).storeId == "s1")
    }

    @Test func anExpiryIsTheUTCMidnightOfTheDayOnThePhone() throws {
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        // 00:30 on the 7th there, still the 6th in UTC.
        let late = try Date("2026-10-06T22:30:00Z", strategy: .iso8601)
        #expect(try InventoryMoveForm.calendarDay(late, in: madrid) == Date("2026-10-07T00:00:00Z", strategy: .iso8601))
    }
}

@MainActor
struct InventoryMoveTests {
    let phone = SignInPhone()

    private func open(adds: Bool, role: String = "MEMBER") async throws -> (InventoryMove, AccountSession) {
        let session = try await phone.session(role: role)
        phone.server.answers["product.getById"] = .milk(stock: 5)
        return (InventoryMove(adds: adds), session)
    }

    @Test func aSaveIsQueuedWithItsUndoAndLeavesTheFormForTheNext() async throws {
        let (move, session) = try await open(adds: true)
        move.pick(milk())
        move.form.quantity = "2"
        move.form.note = "oferta"
        move.submit(in: session)

        let change = try #require(session.queue.state.pending.first)
        #expect(change.path == "inventory.addStock")
        #expect(change.label == .web("offline.addedStock", ["quantity": 2, "unit": "L", "name": "Leche"]))
        #expect(session.notices.visible.first?.canUndo == true)
        #expect((move.form.product, move.form.quantity, move.form.note, move.form.unit) == (nil, "", "", ""))
        #expect(move.reasons.isEmpty)

        // The second tap of a double tap.
        move.submit(in: session)
        #expect(move.reasons.isEmpty)
        #expect(session.queue.state.pending.count == 1)
    }

    @Test func aRefusalSaysWhyInOrderAndOpensWhatIsFolded() async throws {
        let (move, session) = try await open(adds: true)
        move.submit(in: session)
        #expect(move.reasons.map(\.key) == ["inventory.add.errorProductRequired", "inventory.add.errorQuantityRequired",
                                            "inventory.add.errorUnitRequired"])
        #expect(move.showsMore)
        #expect(move.attempts == 1)
        #expect(session.queue.state.pending.isEmpty)
        move.submit(in: session)
        #expect(move.attempts == 2)
    }

    @Test func thePriceErrorGoesWhenEitherHalfChanges() async throws {
        let (move, session) = try await open(adds: true)
        move.pick(milk())
        (move.form.quantity, move.form.price) = ("1", "3")
        move.submit(in: session)
        #expect(move.reasons.map(\.key) == ["inventory.add.errorPriceNeedsStore"])
        #expect(!move.showsMore)
        move.priceOrStoreChanged()
        #expect(move.reasons.isEmpty)
    }

    @Test func whatIsLeftCountsWhatIsNotSent() async throws {
        let (move, session) = try await open(adds: false)
        #expect(move.available(in: session, keys) == "inventory.consume.availableNoProduct")
        move.pick(milk())
        #expect(move.available(in: session, keys) == "inventory.consume.availableLoading")
        await move.stock?.load(from: session.reads)
        #expect(move.available(in: session, keys) == "5 L")
        phone.server.answers["inventory.consumeStock"] = .offline
        session.consume("p1", 4)
        #expect(move.available(in: session, keys) == "1 L")
        move.form.quantity = "2"
        move.submit(in: session)
        #expect(move.reasons.map(\.key) == ["inventory.consume.errorNotEnoughStock"])
    }

    @Test func aFigureThatCannotBeReadStopsNobody() async throws {
        let (move, session) = try await open(adds: false)
        phone.server.answers["product.getById"] = .offline
        move.pick(milk())
        await move.stock?.load(from: session.reads)
        #expect(move.available(in: session, keys) == "inventory.consume.availableUnknown")
        move.form.quantity = "9"
        move.submit(in: session)
        #expect(session.queue.state.pending.map(\.path) == ["inventory.consumeStock"])
    }

    /// Somebody may have added since: what was used is not refused by a figure
    /// nobody can check.
    @Test func anOldFigureStopsNobody() async throws {
        let (move, session) = try await open(adds: false)
        move.pick(milk())
        await move.stock?.load(from: session.reads)
        phone.server.answers["product.getById"] = .offline
        await move.stock?.refresh()
        #expect(move.available(in: session, keys) == "5 L")
        move.form.quantity = "9"
        move.submit(in: session)
        #expect(session.queue.state.pending.count == 1)
    }

    // MARK: Scan mode (`AddStockLayers.test.tsx`, `ConsumeScanMode.test.tsx`)

    @Test func aScannedProductIsSavedAtOnceOneOfIt() async throws {
        let (move, session) = try await open(adds: true)
        let said = await move.saveScanned(milk(), in: session, keys)
        #expect(said == "inventory.add.successBody name=Leche quantity=1 unit=L")
        #expect(move.saved == said)
        #expect(session.queue.state.pending.first?.input["quantity"] == 1)
        // The amount stays for the next one; the product does not.
        #expect(move.form.product == nil)
        #expect(move.form.quantity == "1")
        move.form.quantity = "3"
        // At once: a scan is not the second tap of anything.
        _ = await move.saveScanned(milk(), in: session, keys)
        #expect(session.queue.state.pending.map { $0.input["quantity"] } == [1, 3])
    }

    @Test func aScanWaitsForTheFigureAndSaysWhatIsLeft() async throws {
        let (move, session) = try await open(adds: false)
        let gate = Gate()
        phone.server.gate = gate
        let scan = Task { await move.saveScanned(milk(), in: session, keys) }
        await settle()
        #expect(session.queue.state.pending.isEmpty)
        gate.open()
        #expect(await scan.value == "inventory.consume.successBody left=4 leftUnit=L name=Leche quantity=1 unit=L")
        // Before the first has been sent.
        #expect(await move.saveScanned(milk(), in: session, keys)?.contains("left=3 ") == true)
        move.form.quantity = "4"
        #expect(await move.saveScanned(milk(), in: session, keys) == nil)
        #expect(move.reasons.map(\.key) == ["inventory.consume.errorNotEnoughStock"])
        #expect(session.queue.state.pending.count == 2)
    }

    @Test func aServerThatIsAwayDoesNotHoldTheCamera() async throws {
        let (move, session) = try await open(adds: false)
        phone.server.gate = Gate()
        let scan = Task { await move.saveScanned(milk(), in: session, keys) }
        await phone.clock.advance(InventoryMove.patience)
        // Not "Quedan…": nobody knows.
        #expect(await scan.value == "offline.usedUp name=Leche quantity=1 unit=L")
        #expect(session.queue.state.pending.count == 1)
        phone.server.gate?.open()
    }

    @Test func twoCodesReadAtOnceAreTwoProducts() async throws {
        let (move, session) = try await open(adds: false)
        let gate = Gate()
        phone.server.gate = gate
        let scans = ["p1", "p2"].map { id in Task { await move.saveScanned(milk(id: id), in: session, keys) } }
        await settle()
        gate.open()
        for scan in scans { #expect(await scan.value != nil) }
        #expect(Set(session.queue.state.pending.map { $0.input["productId"] }) == ["p1", "p2"])
    }

    /// `inventory.addStock` is refused to KITCHEN and consuming is not.
    @Test func aKitchenAccountConsumes() async throws {
        let (move, session) = try await open(adds: false, role: "KITCHEN")
        #expect(await move.saveScanned(milk(), in: session, keys) != nil)
        #expect(!session.mayWrite(Procedures.Inventory.addStock))
    }
}

private func milk(id: String = "p1", unit: String = "L") -> PickedProduct {
    PickedProduct(Product(id: id, name: "Leche", defaultUnit: unit, createdAt: .distantPast, updatedAt: .distantPast))
}

private extension ScriptedServer.Answer {
    static func milk(stock: Double) -> Self {
        Self(body: """
        {"result":{"data":{"json":{"id":"p1","name":"Leche","defaultUnit":"L","totalStock":\(stock),\
        "createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-01T00:00:00.000Z"}}}}
        """)
    }
}
