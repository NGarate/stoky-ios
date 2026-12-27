import Foundation
import StokyAPI
import Testing
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `src/__tests__/components/ScanPage.test.tsx`.
@MainActor
struct InventoryScanTests {
    let phone = SignInPhone()
    let code = "8410000111111"

    private func look(_ answer: ScriptedServer.Answer, role: String = "MEMBER") async throws
        -> (InventoryScan, AccountSession, InventoryScan.Destination?) {
        let session = try await phone.session(role: role)
        phone.server.answers = ["product.scanBarcode": answer, "product.resolveScan": .offline]
        let scan = InventoryScan()
        let destination = await scan.look(up: code, in: session)
        return (scan, session, destination)
    }

    private func said(_ session: AccountSession) -> String? { session.notices.visible.first?.phrase.key }

    // MARK: The table

    @Test func whatEachOutcomeLeadsTo() throws {
        func refusal(_ status: Int) -> WriteOutcome {
            .refused(TRPCError(code: "X", httpStatus: status, message: "no"))
        }
        #expect(InventoryScanStep(.notSent, barcode: code) == .queue)
        #expect(InventoryScanStep(.unknown, barcode: code) == .queue)
        #expect(InventoryScanStep(.applied, barcode: code) == .typeAgain)
        #expect(InventoryScanStep(refusal(502), barcode: code) == .typeAgain)
        #expect(InventoryScanStep(refusal(403), barcode: code) == .typeAgain)
        #expect(InventoryScanStep(refusal(429), barcode: code)
            == .create(notice: .web("products.scan.lookupThrottled", ["barcode": .string(code)])))

        var result: ScanResult = try captured(Procedures.Product.scanBarcode)
        let id = result.product!.id
        #expect(InventoryScanStep(result)
            == .product(id: id, notice: .web("products.scan.foundExisting", ["name": "Leche entera"])))
        result.source = .openFoodFacts
        #expect(InventoryScanStep(result)
            == .product(id: id, notice: .web("products.scan.createdFromLookup", ["name": "Leche entera"])))
        (result.product, result.source) = (nil, .notFound)
        #expect(InventoryScanStep(result) == .create(notice: nil))
    }

    // MARK: Doing it

    @Test func aKnownCodeOpensItsProductAndLeavesTheCatalogueAlone() async throws {
        let (_, session, destination) = try await look(.scanned("local"))
        #expect(destination == .product(id: "p1"))
        #expect(said(session) == "products.scan.foundExisting")
        #expect(session.reads.mark == 0)
        #expect(phone.server.changes == [code])
    }

    @Test func aCodeFoundElsewhereRefreshesTheCatalogue() async throws {
        let (_, session, destination) = try await look(.scanned("open_food_facts"))
        #expect(destination == .product(id: "p1"))
        #expect(session.reads.mark == 1)
    }

    @Test func aCodeNobodyKnowsGoesToTheForm() async throws {
        let (_, session, destination) = try await look(.json(#"{"product":null,"source":"not_found"}"#))
        #expect(destination == .newProduct(barcode: code))
        #expect(said(session) == nil)
    }

    @Test func oneTooManyGoesToTheFormSayingWhy() async throws {
        let (_, session, destination) = try await look(.refusal(429))
        #expect(destination == .newProduct(barcode: code))
        #expect(said(session) == "products.scan.lookupThrottled")
        #expect(session.queue.state.pending.isEmpty)
    }

    @Test func withoutASignalTheCodeWaitsOnce() async throws {
        let (scan, session, destination) = try await look(.offline)
        #expect(destination == nil)
        #expect(session.queue.state.pending.map { $0.input["barcode"] } == [.string(code)])
        #expect(said(session) == "products.scan.queuedOffline")
        #expect(session.notices.visible.first?.canUndo == false)
        #expect(scan.problem == nil)

        _ = await scan.look(up: code, in: session)
        #expect(session.queue.state.pending.count == 1)
        #expect(said(session) == "products.scan.alreadyQueued")
        _ = await scan.look(up: "8410000222222", in: session)
        #expect(session.queue.state.pending.count == 2)
    }

    @Test func aRefusalLeavesTheCodeInTheField() async throws {
        let (scan, session, destination) = try await look(.refusal(502))
        #expect(destination == nil)
        #expect(scan.typed == code)
        #expect(scan.problem == .web("products.scan.lookupFailed", ["barcode": .string(code)]))
        #expect(scan.looking == nil)
        #expect(session.queue.state.pending.isEmpty)
        // The next one starts clean.
        phone.server.answers["product.scanBarcode"] = .scanned("local")
        _ = await scan.look(up: code, in: session)
        #expect(scan.problem == nil)
    }

    /// The queue takes no scan from it, so nothing is claimed.
    @Test func aKitchenAccountWithoutASignalIsToldSo() async throws {
        let (scan, session, _) = try await look(.offline, role: "KITCHEN")
        #expect(session.queue.state.pending.isEmpty)
        #expect(said(session) == nil)
        #expect(scan.problem?.key == "products.scan.lookupFailed")
        #expect(scan.typed == code)
    }

    @Test func oneCodeAtATime() async throws {
        let session = try await phone.session()
        phone.server.answers["product.scanBarcode"] = .scanned("local")
        let gate = Gate()
        phone.server.gate = gate
        let scan = InventoryScan()
        let first = Task { await scan.look(up: code, in: session) }
        await settle()
        #expect(scan.looking == code)
        #expect(await scan.look(up: "8410000222222", in: session) == nil)
        gate.open()
        #expect(await first.value == .product(id: "p1"))
        #expect(phone.server.changes == [code])
    }
}

private extension ScriptedServer.Answer {
    static func json(_ json: String) -> Self { Self(body: #"{"result":{"data":{"json":\#(json)}}}"#) }

    static func scanned(_ source: String) -> Self {
        json(#"{"source":"\#(source)","product":{"id":"p1","name":"Leche","defaultUnit":"L","createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-01T00:00:00.000Z"}}"#)
    }
}
