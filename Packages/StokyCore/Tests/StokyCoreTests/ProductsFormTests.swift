import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ports `NewProductPage.test.tsx` and `ProductDetailsForm.test.tsx`.
@MainActor
struct ProductsFormTests {
    let phone = SignInPhone()
    let milk: Product

    init() throws { milk = try captured(Procedures.Product.getByBarcode)! }

    private func body(_ procedure: String) throws -> JSONValue? {
        try phone.server.calls(to: procedure).last?.httpBody.map { try JSONValue.parse($0) }?["json"]
    }

    private static func scan(_ source: String, _ product: String) -> ScriptedServer.Answer {
        .init(body: #"{"result":{"data":{"json":{"source":"\#(source)","product":\#(product)}}}}"#)
    }

    private static func product(_ name: String, barcode: String = "8480000100000") -> String {
        #"{"id":"p9","name":"\#(name)","barcode":"\#(barcode)","defaultUnit":"unit","totalStock":0,"createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-01T00:00:00.000Z"}"#
    }

    // MARK: The rules

    @Test func onlyWhatIsWrongIsSaid() {
        var form = ProductForm()
        form.name = "  "
        form.unit = ""
        form.minStock = "-1"
        #expect(form.problems(in: "products.new") == [
            .name: .web("products.new.errorNameRequired"),
            .unit: .web("products.new.errorUnitRequired"),
            .minStock: .web("products.new.errorMinStockInvalid"),
        ])
        form.name = "Pan"
        form.unit = "unit"
        form.minStock = ""
        #expect(form.problems(in: "products.new").isEmpty)
    }

    @Test func aMinimumIsZeroOrMoreWithEitherSeparator() {
        #expect(["0", "2,5", " 2.5 ", "", "dos", "-1", "inf", "nan"].map(Amount.typed) == [0, 2.5, 2.5, nil, nil, nil, nil, nil])
    }

    /// "" would be a barcode, and the second product without one would clash.
    @Test func whatIsBlankIsLeftOutOfANewOneAndClearedInAnOldOne() throws {
        var form = ProductForm()
        form.name = " Pan "
        form.barcode = "  "
        form.brand = " Bimbo "
        form.minStock = "1,5"
        #expect(try form.creation.jsonValue() == ["name": "Pan", "brand": "Bimbo", "defaultUnit": "unit", "minStock": 1.5])
        #expect(try form.update(of: "p").jsonValue() == [
            "id": "p", "name": "Pan", "barcode": .null, "brand": "Bimbo", "category": .null, "defaultUnit": "unit", "minStock": 1.5,
        ])
    }

    @Test func aCodeIsTakenByAnotherProductAndNeverByItsOwn() {
        var new = ProductForm(barcode: "8480000100000")
        #expect(new.takenBy == nil)
        new.holder = milk
        #expect(new.takenBy?.name == "Leche entera")
        #expect(new.problems(in: "products.new")[.barcode] == .web("products.new.errorBarcodeTaken", ["name": "Leche entera"]))
        // The answer was about the code before this one.
        new.barcode = "84800001000001"
        #expect(new.takenBy == nil)

        var own = ProductForm(milk)
        own.holder = milk
        #expect(own.takenBy == nil)
        #expect(own.minStock == "2.5")
    }

    // MARK: A new product

    @Test func itIsCreatedOnceAndTheScanThatAskedForItIsSettled() async throws {
        let session = try await phone.session()
        phone.server.answers["product.resolveScan"] = .refusal(404)
        session.write(Procedures.Product.resolveScan, BarcodeInput(barcode: "8480000100000"),
                      "products.scan.queuedOffline", ["barcode": "8480000100000"], undo: false)
        await settle()
        let scan = try #require(session.queue.state.failed.first)

        let editor = ProductEditor(barcode: "8480000100000", pendingScan: scan.id, in: session)
        #expect(await editor.save() == false)
        #expect(editor.messages == [.web("products.new.errorNameRequired")])
        #expect(editor.refusals == 1)
        #expect(phone.server.calls(to: "product.create").isEmpty)

        editor.form.name = "Pan"
        let gate = Gate()
        phone.server.gate = gate
        let first = Task { await editor.save() }
        await settle()
        #expect(editor.isBusy)
        let second = Task { await editor.save() }
        await settle()
        gate.open()
        #expect(await second.value == false)
        // `.ok` is not a product: it was saved, and only the answer is unreadable.
        #expect(await first.value)
        #expect(phone.server.calls(to: "product.create").count == 1)
        #expect(editor.created?.sentence == .web("products.new.successCreated", ["name": "Pan"]))
        #expect(session.queue.state.failed.isEmpty)
    }

    @Test func aRefusalIsWordedAndWhatWasTypedStays() async throws {
        let session = try await phone.session()
        let editor = ProductEditor(in: session)
        editor.form.name = "Pan"
        func refused(_ answer: ScriptedServer.Answer) async -> [Phrase] {
            phone.server.answers["product.create"] = answer
            #expect(await editor.save() == false)
            return editor.messages
        }
        let conflict = ScriptedServer.Answer(status: 409, body: """
        {"error":{"json":{"message":"That already exists","code":-32009,"data":{"code":"CONFLICT","httpStatus":409}}}}
        """)
        #expect(await refused(conflict) == [.web("products.new.errorBarcodeTakenServer")])
        #expect(await refused(.refusal(403, "No household")) == [.web("products.new.errorNoHousehold")])
        #expect(await refused(.refusal(400)) == [.web("products.new.errorGeneric")])
        #expect(await refused(.offline) == [.writeNotSent])
        let revision = session.reads.revision
        #expect(await refused(.init(failure: .timedOut)) == [.writeUnknown])
        #expect(session.reads.revision == revision + 1)
        #expect(editor.form.name == "Pan")
        #expect(editor.created == nil)
        for key in ["errorBarcodeTakenServer", "errorNoHousehold", "errorGeneric", "errorNameRequired", "errorBarcodeTaken",
                    "errorUnitRequired", "errorMinStockInvalid"] {
            for page in ["products.new", "products.edit"] { #expect(try catalogue(has: "\(page).\(key)"), "\(page).\(key)") }
        }
    }

    @Test func aCatalogueThatKnowsTheCodeMakesTheProduct() async throws {
        let session = try await phone.session()
        phone.server.answers["product.scanBarcode"] = Self.scan("open_food_facts", Self.product("Nutella"))
        let editor = ProductEditor(barcode: "8480000100000", in: session)
        await editor.lookUp()
        #expect(editor.created?.sentence == .web("products.new.successCreatedFromLookup", ["name": "Nutella"]))
        #expect(editor.lookup == nil)
        editor.startAgain()
        #expect(editor.form.barcode.isEmpty)
    }

    @Test func oneTheHouseholdHadIsAClashAndNotACreation() async throws {
        let session = try await phone.session()
        phone.server.answers["product.scanBarcode"] = Self.scan("local", Self.product("Nocilla"))
        let editor = ProductEditor(barcode: "8480000100000", in: session)
        await editor.lookUp()
        #expect(editor.created == nil)
        #expect(editor.messages == [.web("products.new.errorBarcodeTaken", ["name": "Nocilla"])])
        #expect(editor.form.takenBy?.name == "Nocilla")
        #expect(editor.refusals == 1)
    }

    @Test func aCatalogueThatDoesNotKnowOrDoesNotAnswerLeavesTheForm() async throws {
        let session = try await phone.session()
        let editor = ProductEditor(barcode: "8480000100000", in: session)
        editor.form.name = "Pan"
        phone.server.answers["product.scanBarcode"] = Self.scan("not_found", "null")
        await editor.lookUp()
        #expect(editor.lookup == .notFound)
        phone.server.answers["product.scanBarcode"] = .offline
        await editor.lookUp()
        #expect(editor.lookup == .failed)
        #expect(phone.server.calls(to: "getByBarcode").isEmpty)
        // Nobody knows whether this one made it: whoever has the code now says so.
        phone.server.answers["product.scanBarcode"] = .init(failure: .networkConnectionLost)
        phone.server.answers["product.getByBarcode"] = .init(body: #"{"result":{"data":{"json":\#(Self.product("Nutella"))}}}"#)
        await editor.lookUp()
        #expect(editor.form.takenBy?.name == "Nutella")
        #expect(editor.form.name == "Pan")
    }

    @Test func theCodeIsAskedAboutOnceItIsOne() async throws {
        let session = try await phone.session()
        phone.server.answers["product.getByBarcode"] = .init(body: #"{"result":{"data":{"json":\#(Self.product("Nocilla"))}}}"#)
        let editor = ProductEditor(barcode: "84800", in: session)
        await editor.checkBarcode()
        #expect(phone.server.calls(to: "getByBarcode").isEmpty)
        editor.form.barcode = "8480000100000"
        // One digit more was typed meanwhile.
        let early = Task { await editor.checkBarcode() }
        early.cancel()
        await early.value
        #expect(phone.server.calls(to: "getByBarcode").isEmpty)
        await editor.checkBarcode()
        #expect(editor.form.takenBy?.name == "Nocilla")
    }

    // MARK: Correcting one

    @Test func aCorrectionIsUndoneByPuttingTheRowBack() async throws {
        let session = try await phone.session()
        let editor = ProductEditor(milk, in: session)
        editor.form.name = " Leche fresca "
        editor.form.brand = ""
        #expect(await editor.save())
        #expect(try body("product.update")?["name"] == "Leche fresca")
        #expect(try body("product.update")?["brand"] == .null)

        let saved = try #require(session.notices.visible.first)
        #expect(saved.phrase == .web("products.edit.saved", ["name": "Leche fresca"]))
        session.notices.undo(saved.id)
        await settle()
        #expect(try body("product.update") == [
            "id": .string(milk.id), "name": "Leche entera", "barcode": "8480000100000", "brand": "Hacendado",
            "category": "Lácteos", "defaultUnit": "l", "minStock": 2.5,
        ])
        let undone = try #require(session.notices.visible.first)
        #expect(undone.phrase == .web("products.edit.undone", ["name": "Leche entera"]))
        #expect(!undone.canUndo)
    }

    @Test func anUndoThatIsRefusedSaysSo() async throws {
        let session = try await phone.session()
        #expect(await ProductEditor(milk, in: session).save())
        phone.server.answers["product.update"] = .refusal(400)
        session.notices.undo(try #require(session.notices.visible.first).id)
        await settle()
        let failed = try #require(session.notices.visible.first)
        #expect(failed.phrase == .web("products.edit.undoFailed", ["name": "Leche entera"]))
        #expect(failed.isFailure)
    }
}
