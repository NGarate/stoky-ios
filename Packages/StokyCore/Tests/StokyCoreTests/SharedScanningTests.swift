import Foundation
import StokyAPI
import Testing
@testable import StokyCore

struct SharedScanGateTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func after(_ seconds: TimeInterval) -> Date { start + seconds }

    @Test func aCodeHeldInFrontOfTheCameraIsReadOnce() {
        var gate = ScanGate(continuous: true, at: start)
        #expect(gate.accept("8410000000017", at: start) == "8410000000017")
        // Never out of sight for two seconds, however long it takes.
        for second in stride(from: 0.5, through: 10, by: 0.5) {
            #expect(gate.accept("8410000000017", at: after(second)) == nil)
        }
        #expect(gate.accept("8410000000017", at: after(12)) == "8410000000017")
    }

    @Test func anotherCodeIsReadAtOnceUnlessItReadsOnlyOne() {
        var continuous = ScanGate(continuous: true, at: start)
        var single = ScanGate(continuous: false, at: start)
        #expect(continuous.accept("8410000000017", at: start) != nil)
        #expect(single.accept("8410000000017", at: start) != nil)
        #expect(continuous.accept("20000011", at: after(0.1)) == "20000011")
        #expect(single.accept("20000011", at: after(0.1)) == nil)
        single.reopen(at: after(60))
        // The one it read may still be there; another is another.
        #expect(single.accept("8410000000017", at: after(61)) == nil)
        #expect(single.accept("20000011", at: after(61)) == "20000011")
    }

    @Test func whileBusyNothingIsReadAndWhatIsInViewIsNotReadAfterwards() {
        var gate = ScanGate(continuous: true, at: start)
        #expect(gate.accept("8410000000017", at: start) != nil)
        #expect(gate.accept("8410000000017", at: after(1.5), isBusy: true) == nil)
        #expect(gate.accept("20000011", at: after(2.5), isBusy: true) == nil)
        #expect(gate.accept("8410000000017", at: after(3)) == nil)
        #expect(gate.accept("20000011", at: after(3)) == "20000011")
    }

    @Test func aCodeAlreadyDealtWithIsNotReadAgainWhenTheCameraComesBack() {
        var gate = ScanGate(continuous: true, justRead: "8410000000017", at: start)
        #expect(gate.accept("8410000000017", at: after(1)) == nil)
        #expect(gate.accept("20000011", at: after(1)) == "20000011")
    }

    /// `MultiFormatUPCEANReader` in the web's reader: the code is stored without the 0.
    @Test func anAmericanCodeIsReadAsTheWebReadsIt() {
        var gate = ScanGate(continuous: true, at: start)
        #expect(gate.accept("0012345678905", at: start) == "012345678905")
        #expect(gate.accept("01234565", at: start) == "01234565")
    }

    @Test(arguments: ["https://example.org", "12345", "123456789012345", "ABC-123456", ""])
    func whatTheServerWouldRefuseIsNotACode(_ payload: String) {
        var gate = ScanGate(continuous: false, at: start)
        #expect(gate.accept(payload, at: start) == nil)
        #expect(ScanGate.typed(payload) == nil)
        // It did not use up the one read.
        #expect(gate.accept("8410000000017", at: start) != nil)
    }

    @Test func aTypedCodeIsTrimmed() {
        #expect(ScanGate.typed(" 123456\n") == "123456")
    }

    @Test func eachReasonForNoPictureIsToldApart() {
        #expect(CameraProblem(isSupported: false, isAuthorized: false, isAvailable: false) == .missing)
        #expect(CameraProblem(isSupported: true, isAuthorized: false, isAvailable: false) == .denied)
        #expect(CameraProblem(isSupported: true, isAuthorized: true, isAvailable: false) == .denied)
        #expect(CameraProblem(isSupported: true, isAuthorized: true, isAvailable: true) == nil)
    }
}

/// `src/__tests__/components/ScanProductDialog.test.tsx` and `ProductPicker.test.tsx`.
@MainActor
struct SharedProductScanTests {
    let phone = SignInPhone()
    private let code = "8410000000017"

    private static func product(_ id: String, _ name: String, barcode: String? = nil) -> String {
        """
        {"id":"\(id)","name":"\(name)","brand":null,"defaultUnit":"L","barcode":\(barcode.map { "\"\($0)\"" } ?? "null"),\
        "createdAt":"2026-10-06T09:05:00.000Z","updatedAt":"2026-10-06T09:05:00.000Z"}
        """
    }

    private func answer(_ json: String) -> ScriptedServer.Answer {
        ScriptedServer.Answer(body: #"{"result":{"data":{"json":\#(json)}}}"#)
    }

    private var milk: String { Self.product("p1", "Leche", barcode: code) }
    private func calls(_ path: String) -> Int { phone.server.calls(to: path).count }

    /// A scan of a code the household does not know.
    private func unknown() async throws -> ProductScan {
        let scan = ProductScan(try await phone.session())
        phone.server.answers["product.getByBarcode"] = answer("null")
        #expect(await scan.look(code) == nil)
        #expect(scan.phase == .unknown(code))
        return scan
    }

    @Test func aKnownCodeIsItsProduct() async throws {
        let scan = ProductScan(try await phone.session())
        phone.server.answers["product.getByBarcode"] = answer(milk)
        let found = await scan.look(code)
        #expect(found?.id == "p1" && found?.barcode == code)
        // Until the screen says to go on, nothing else is read.
        #expect(scan.phase == .looking(code))
        scan.restart()
        #expect(scan.phase == .scanning)
    }

    @Test func aLookupThatFailedIsNotAnUnknownCode() async throws {
        let scan = ProductScan(try await phone.session())
        phone.server.answers["product.getByBarcode"] = .offline
        #expect(await scan.look(code) == nil)
        #expect(scan.phase == .failed(code))
        phone.server.answers["product.getByBarcode"] = answer(milk)
        #expect(await scan.look(code)?.id == "p1")
    }

    @Test func anUnknownCodeIsLookedUpOutside() async throws {
        let scan = try await unknown()
        phone.server.answers["product.scanBarcode"] = answer(#"{"product":\#(milk),"source":"open_food_facts"}"#)
        #expect(await scan.lookUpOutside()?.id == "p1")
    }

    @Test func outsideDoesNotKnowItEither() async throws {
        let scan = try await unknown()
        phone.server.answers["product.scanBarcode"] = answer(#"{"product":null,"source":"not_found"}"#)
        #expect(await scan.lookUpOutside() == nil)
        #expect(scan.lookupMissed && scan.problem == nil && scan.work == nil)
        scan.restart()
        #expect(!scan.lookupMissed)
    }

    @Test func aRefusedLookupSaysSo() async throws {
        let scan = try await unknown()
        phone.server.answers["product.scanBarcode"] = .refusal(429)
        #expect(await scan.lookUpOutside() == nil)
        #expect(scan.problem == .web("products.scanPick.lookupFailed") && !scan.lookupMissed)
    }

    @Test func aProductIsCreatedWithTheCodeOnIt() async throws {
        let scan = try await unknown()
        phone.server.answers["product.create"] = answer(milk)
        #expect(await scan.create(named: "Leche")?.id == "p1")
        let sent = try #require(phone.server.calls(to: "product.create").first?.httpBody)
        let input = try JSONValue.parse(sent)["json"]
        #expect(input?["barcode"]?.stringValue == code && input?["name"]?.stringValue == "Leche")
    }

    @Test func aCreationWhoseAnswerWasLostIsLookedForNotRepeated() async throws {
        let scan = try await unknown()
        phone.server.answers["product.create"] = .init(failure: .timedOut)
        phone.server.answers["product.getByBarcode"] = answer(milk)
        #expect(await scan.create(named: "Leche")?.id == "p1")
        #expect(calls("product.create") == 1)
    }

    @Test func aCreationThatDidNotHappenSaysWhy() async throws {
        let session = try await phone.session()
        let input = CreateProductInput(name: "Leche")
        phone.server.answers["product.create"] = .refusal(403)
        #expect(await session.createProduct(input) == .failed(.web("products.scanPick.createFailed")))
        phone.server.answers["product.create"] = .offline
        #expect(await session.createProduct(input) == .failed(.writeNotSent))
        phone.server.answers["product.create"] = .init(failure: .timedOut)
        #expect(await session.createProduct(input) == .failed(.writeUnknown))
        // Nothing to look for it by.
        #expect(calls("product.getByBarcode") == 0)
    }

    @Test func aCodeIsPutOnTheProductItBelongsTo() async throws {
        let session = try await phone.session()
        let bread = PickedProduct(try decode(Self.product("p2", "Pan", barcode: "20000011")))
        phone.server.answers["product.update"] = answer(Self.product("p2", "Pan", barcode: code))
        let saved = await session.saveCode(code, on: bread)
        #expect(saved.isSaved)
        #expect(saved.note == .web("products.scanPick.assignSaved", ["code": .string(code), "name": "Pan"]))
        phone.server.answers["product.update"] = .refusal(409)
        let refused = await session.saveCode(code, on: bread)
        #expect(!refused.isSaved && refused.note == .web("products.scanPick.assignFailed"))
    }

    @Test func aCodeInTheSearchIsItsProductAndANameIsOnlyAFilter() throws {
        let listed = [try decode(milk), try decode(Self.product("p2", "Pan"))]
        #expect(ProductChoices(listed, chosen: nil, search: " \(code) ").exactMatch?.id == "p1")
        #expect(ProductChoices(listed, chosen: nil, search: "Leche").exactMatch == nil)
        // A product without a code is not what an empty search looks for.
        #expect(ProductChoices(listed, chosen: nil, search: "").exactMatch == nil)
    }

    @Test func theChosenProductIsOfferedAlsoWhenTheSearchLeavesItOut() throws {
        let bread = try decode(Self.product("p2", "Pan")), old = PickedProduct(try decode(Self.product("p1", "Leche")))
        let left = ProductChoices([bread], chosen: old, search: "pan")
        #expect(left.products.map(\.id) == ["p1", "p2"])
        // The list knows of a code saved since.
        let listed = ProductChoices([bread, try decode(milk)], chosen: old, search: "")
        #expect(listed.products.map(\.id) == ["p2", "p1"] && listed.chosen?.barcode == code)
    }

    private func decode(_ json: String) throws -> Product {
        try Procedures.Product.getById.decode(.parse(Data(json.utf8)))
    }
}
