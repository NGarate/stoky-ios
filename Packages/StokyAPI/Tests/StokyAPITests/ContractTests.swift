import Foundation
import Testing
@testable import StokyAPI

/// The server's own answers, and the inputs it accepted, as
/// `scripts/capture-contracts.ts` wrote them to `contracts/`.
struct ContractTests {
    @Test(arguments: Capture.all)
    func theServersOwnWords(_ capture: Capture) async throws {
        try await capture.check()
    }

    /// A capture nobody reads here is drift nobody would see.
    @Test func everyCaptureIsRead() throws {
        let read = Set(Capture.all.map(\.name))
        #expect(read.count == Capture.all.count, "a name is listed twice")
        #expect(try Capture.names(in: "") == read)
        #expect(try Capture.names(in: "requests").isSubset(of: read))
    }
}

/// One file of `contracts/`, and what must be found in it.
struct Capture: Sendable, CustomTestStringConvertible {
    let name: String
    let check: @Sendable () async throws -> Void
    var testDescription: String { name }

    /// Separate statements, because the compiler gives up on one long array.
    @resultBuilder enum List {
        static func buildBlock(_ captures: Capture...) -> [Capture] { captures }
    }

    static let folder = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../contracts").standardizedFileURL

    static func names(in subfolder: String) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: subfolder).path)
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }

    static func text(_ name: String) throws -> String {
        try String(contentsOf: folder.appending(path: name + ".json"), encoding: .utf8)
    }

    static func request(_ name: String) throws -> JSONValue? {
        guard try names(in: "requests").contains(name) else { return nil }
        return try .parse(Data(text("requests/" + name).utf8))
    }

    /// Calls the procedure as a screen would and answers with the captured body.
    /// `spelledOut` is what this client sends and the web leaves to the server's
    /// default.
    static func answer<I, O>(_ name: String, _ procedure: Procedure<I, O>, _ input: I, spelledOut: [String: JSONValue] = [:],
                             _ expectations: @escaping @Sendable (O) throws -> Void) -> Capture {
        Capture(name: name) {
            #expect(name == procedure.path || name.hasPrefix(procedure.path + "."))
            let transport = try ScriptedTransport(body: text(name))
            let output = try await transport.client.call(procedure, input)

            let sent = try #require(transport.requests.first)
            if case .object(var envelope)? = try request(name) {
                if case .object(let json)? = envelope["json"] {
                    envelope["json"] = .object(json.merging(spelledOut) { $1 })
                }
                let input = procedure.kind == .query ? sent.queryInput : sent.bodyJSON
                #expect(input == JSONValue.object(envelope))
            } else {
                #expect(I.self == NoInput.self, "no request was captured to compare with")
                #expect(sent.queryInput == nil)
            }
            try expectations(output)
        }
    }

    static func answer<O>(_ name: String, _ procedure: Procedure<NoInput, O>,
                          _ expectations: @escaping @Sendable (O) throws -> Void) -> Capture {
        answer(name, procedure, NoInput(), expectations)
    }

    static func done<I>(_ name: String, _ procedure: Procedure<I, Success>, _ input: I) -> Capture {
        answer(name, procedure, input) { #expect($0.success) }
    }

    static func refusal(_ name: String, _ expected: TRPCError) -> Capture {
        Capture(name: name) {
            let body = try text(name)
            let retryAfter = try JSONValue.parse(Data(body.utf8))["headers"]?["retry-after"]?.stringValue
            let transport = ScriptedTransport(status: expected.httpStatus, body: body, headers: retryAfter.map { ["Retry-After": $0] } ?? [:])
            let error = await #expect(throws: TRPCClientError.self) {
                try await transport.client.mutate(path: "x", json: [:], dateKeys: [])
            }
            guard case .server(let refusal) = error else { Issue.record("\(String(describing: error))"); return }
            #expect(refusal == expected)
        }
    }

    /// Better Auth's own endpoints: the whole exchange, in a file each way.
    static func exchange(_ name: String, _ expectations: @escaping @Sendable (ScriptedTransport) async throws -> Void) -> Capture {
        Capture(name: name) {
            let captured = try JSONValue.parse(Data(text(name).utf8))
            guard case .object(let headers)? = captured["headers"], let status = captured["status"]?.numberValue else {
                Issue.record("not an exchange"); return
            }
            let transport = ScriptedTransport(
                status: Int(status), body: String(decoding: try #require(captured["body"]).serialized(), as: UTF8.self),
                headers: headers.compactMapValues(\.stringValue))
            try await expectations(transport)
            // As in `capture`, only what was accepted is worth keeping.
            let accepted = try request(name)
            #expect(status != 200 || transport.requests.first?.bodyJSON == accepted)
        }
    }

    /// A code, and what `BearerSignIn` makes of the answer to it.
    static func secondStep(_ name: String, _ kind: BearerSignIn.CodeKind, _ expected: BearerSignIn.CodeOutcome) -> Capture {
        exchange("auth.two-factor." + name) { transport in
            let code = try request("auth.two-factor." + name)?["code"]?.stringValue ?? "000000"
            let outcome = try await BearerSignIn.verify(code, kind, challenge: "c", on: testServer, over: transport)
            #expect(outcome == expected)
        }
    }

    static let all = auth + twoStep + household + product + location + inventory + shopping + receipt + store + price + refusals
}

private func id(_ number: Int) -> String { "cfixture" + String(repeating: "0", count: 17 - "\(number)".count) + "\(number)" }
private func sessionID(_ number: Int) -> String { "cfixture" + String(repeating: "0", count: 24 - "\(number)".count) + "\(number)" }
private func date(_ text: String) -> Date { ISO8601.date(text)! }
private func replay(_ number: Int) -> Replayable {
    Replayable(idempotencyKey: UUID(uuidString: "00000000-0000-4000-8000-00000000000\(number)")!, composedByUserId: id(1))
}
private let password = "cocina despensa nevera"

private let paula = BearerSignIn.CodeOutcome.signedIn(
    token: "<redacted>", user: .init(id: id(56), email: "paula@example.com", name: "Paula"))

private extension Capture {
    @List static var twoStep: [Capture] {
        exchange("auth.sign-in.two-factor") { transport in
            let outcome = try await BearerSignIn.signIn(testServer, email: "paula@example.com", password: password, over: transport)
            #expect(outcome == .twoStepRequired(challenge: "<redacted>"))
        }
        secondStep("totp", .totp, paula)
        secondStep("backup-code", .backup, paula)
        secondStep("wrong-code", .totp, .wrongCode)
        secondStep("wrong-backup-code", .backup, .wrongCode)
        secondStep("expired", .totp, .startAgain)
        secondStep("too-many-tries", .totp, .startAgain)
        secondStep("locked", .totp, .accountLocked)
        secondStep("codes-spent", .totp, .codesSpent)
        secondStep("unreadable", .totp, .unreadable)
    }

    @List static var auth: [Capture] {
        exchange("auth.sign-in") { transport in
            let outcome = try await BearerSignIn.signIn(testServer, email: "olivia@example.com", password: password, over: transport)
            #expect(outcome == .signedIn(token: "<redacted>", user: .init(id: id(1), email: "olivia@example.com", name: "Olivia")))
        }
        exchange("auth.sign-out") { transport in
            let ended = try await BearerSignIn.signOut(testServer, token: "t", over: transport)
            #expect(ended)
        }
        answer("auth.register", Procedures.Auth.register,
               RegisterInput(email: "olivia@example.com", name: "Olivia", password: password, householdName: "Casa Contratos")) {
            #expect($0.user == .init(id: id(1), email: "olivia@example.com", name: "Olivia"))
        }
        answer("auth.me", Procedures.Auth.me) {
            #expect($0.id == id(1))
            #expect($0.role == .owner)
            #expect($0.locale == "es")
            #expect($0.snackbarDuration == .default)
            #expect(!$0.twoFactorEnabled)
            #expect($0.household == Household(id: id(2), name: "Casa Contratos", tabName: nil, appName: nil))
        }
        // Left out of `Procedures`: only a browser's session needs it.
        answer("auth.session", Procedure<NoInput, JSONValue>("auth.session", .query)) { #expect($0["kind"] == "idle") }
        answer("auth.session.signed-out", Procedure<NoInput, JSONValue>("auth.session", .query)) { #expect($0.isNull) }
        answer("auth.setSnackbarDuration", Procedures.Auth.setSnackbarDuration, SnackbarPreference(snackbarDuration: .long)) {
            #expect($0.snackbarDuration == .long)
        }
        answer("auth.listSessions", Procedures.Auth.listSessions) {
            let session = try #require($0.first)
            #expect(session.device == .init(browser: "Stoky", os: "iOS"), "the User-Agent did not name the app")
            #expect(session.current == true)
            #expect(session.remembered)
            #expect(session.screen == nil)
            #expect(session.expiresAt > session.lastUsedAt)
        }
        answer("auth.endSessions", Procedures.Auth.endSessions, EndSessionsInput(currentPassword: password, scope: .others)) {
            #expect($0 == EndedSessions(ended: 0, includedCurrent: false))
        }
        answer("auth.endSessions.one", Procedures.Auth.endSessions,
               EndSessionsInput(currentPassword: password, scope: .one, sessionId: sessionID(56))) {
            #expect($0 == EndedSessions(ended: 1, includedCurrent: false))
        }
        done("auth.changePassword", Procedures.Auth.changePassword,
             ChangePasswordInput(currentPassword: password, newPassword: "lentejas con chorizo"))
        answer("auth.confirmPassword", Procedures.Auth.confirmPassword, CurrentPasswordInput(currentPassword: password)) {
            #expect($0.expiresAt > date("2026-01-01T00:00:00.000Z"))
        }
    }

    @List static var household: [Capture] {
        answer("household.current", Procedures.Household.current) {
            #expect($0.role == .owner)
            #expect($0.household?.name == "Casa Contratos")
        }
        answer("household.update", Procedures.Household.update,
               UpdateHouseholdInput(name: "Casa Contratos", tabName: "Casa", appName: "")) {
            #expect($0 == Household(id: id(2), name: "Casa Contratos", tabName: "Casa", appName: nil))
        }
        answer("household.members", Procedures.Household.members) {
            #expect($0.map(\.role) == [.owner, .kitchen])
            #expect($0.map(\.twoFactorEnabled) == [false, false])
        }
        answer("household.addMember", Procedures.Household.addMember,
               AddMemberInput(name: "Vega", email: "vega@example.com", password: password, role: .member)) {
            #expect($0 == Member(id: id(55), name: "Vega", email: "vega@example.com", role: .member, twoFactorEnabled: nil))
        }
        answer("household.updateRole", Procedures.Household.updateRole, UpdateRoleInput(userId: id(55), role: .admin)) {
            #expect($0.role == .admin)
        }
        done("household.removeMember", Procedures.Household.removeMember, UserIDInput(userId: id(55)))
        answer("household.memberSessions", Procedures.Household.memberSessions, UserIDInput(userId: id(4))) {
            #expect($0.map(\.device.os) == ["iOS"])
            #expect($0.first?.current == nil)
        }
        answer("household.endMemberSessions", Procedures.Household.endMemberSessions, EndMemberSessionsInput(userId: id(4))) {
            #expect($0 == EndedSessions(ended: 1, includedCurrent: nil))
        }
        answer("household.endHouseholdSessions", Procedures.Household.endHouseholdSessions, CurrentPasswordInput(currentPassword: password)) {
            #expect($0.ended == 1)
        }
        done("household.resetMemberPassword", Procedures.Household.resetMemberPassword,
             ResetMemberPasswordInput(userId: id(55), newPassword: "croquetas de jamon"))
        answer("household.removeMemberTwoFactor", Procedures.Household.removeMemberTwoFactor,
               RemoveMemberTwoFactorInput(userId: id(55), currentPassword: password)) {
            #expect($0.ended == 0)
        }
    }

    @List static var product: [Capture] {
        answer("product.list", Procedures.Product.list, ProductListInput(limit: 100)) {
            #expect($0.products.map(\.name) == ["Garbanzos", "Leche entera", "Tomate"])
            #expect($0.products.map(\.totalStock) == [4, 3.5, 0])
            #expect($0.products.map(\.minStock) == [nil, 2.5, 1])
            #expect($0.products.last?.updatedAt == date("2026-01-03T10:00:00.000Z"))
            #expect($0.nextCursor == nil, "a null tagged `undefined`")
        }
        answer("product.list.page", Procedures.Product.list, ProductListInput(limit: 1)) {
            #expect($0.products.count == 1)
            #expect($0.nextCursor == id(7))
        }
        answer("product.list.empty", Procedures.Product.list, ProductListInput(search: "nada"), spelledOut: ["limit": 20]) {
            #expect($0 == ProductPage(products: [], nextCursor: nil))
        }
        answer("product.getById", Procedures.Product.getById, ByID(id: id(7))) {
            #expect($0.totalStock == 3.5)
            #expect($0.stockEntries?.map(\.quantity) == [1, 1, -0.5, 2])
            #expect($0.stockEntries?.map(\.location?.name) == ["Nevera", nil, nil, "Nevera"])
            #expect($0.priceRecords?.map(\.price) == [1.2, 1.95])
            #expect($0.priceRecords?.first?.store.name == "Frutería")
            #expect($0.priceRecords?.first?.unitPrice == nil)
            #expect($0.openFoodFactsData?["nova_group"] == 1)
        }
        answer("product.getByBarcode", Procedures.Product.getByBarcode, BarcodeInput(barcode: "8480000100000")) {
            #expect($0?.brand == "Hacendado")
            #expect($0?.totalStock == 3.5)
            #expect($0?.stockEntries == nil)
        }
        answer("product.getByBarcode.missing", Procedures.Product.getByBarcode, BarcodeInput(barcode: "0000000000000")) {
            #expect($0 == nil)
        }
        answer("product.suggestions", Procedures.Product.suggestions) {
            #expect($0 == ProductSuggestions(brands: ["Hacendado"], categories: ["Lácteos", "Verdura"], units: ["kg", "l", "unit"]))
        }
        answer("product.create", Procedures.Product.create,
               CreateProductInput(name: "Arroz", barcode: "8480000200000", brand: "La Fallera", category: "Despensa",
                                  defaultUnit: "kg", minStock: 1)) {
            #expect($0.barcode == "8480000200000")
            #expect($0.minStock == 1)
            #expect($0.totalStock == nil)
        }
        answer("product.update", Procedures.Product.update,
               UpdateProductInput(id: id(44), name: "Arroz bomba", barcode: .some(nil), brand: "La Fallera", category: .some(nil),
                                  defaultUnit: "kg", minStock: 0.5)) {
            #expect($0.name == "Arroz bomba")
            #expect($0.barcode == nil)
            #expect($0.minStock == 0.5)
        }
        done("product.delete", Procedures.Product.delete, ByID(id: id(44)))
        answer("product.scanBarcode", Procedures.Product.scanBarcode, BarcodeInput(barcode: "8480000100000")) {
            #expect($0.source == .local)
            #expect($0.product?.totalStock == 2.25)
        }
        answer("product.resolveScan", Procedures.Product.resolveScan, Replayed(BarcodeInput(barcode: "8480000100000"), replay: replay(6))) {
            #expect($0.source == .local)
            #expect($0.product?.name == "Leche entera")
            #expect($0.product?.totalStock == nil)
        }
    }

    @List static var location: [Capture] {
        answer("location.list", Procedures.Location.list) {
            #expect($0.map(\.name) == ["Cocina", "Nevera"])
            #expect($0.map(\.count?.stockEntries) == [0, 2])
            #expect($0.first?.children?.map(\.name) == ["Nevera"])
            #expect($0.first?.children?.first?.count == nil)
        }
        answer("location.getTree", Procedures.Location.getTree) {
            #expect($0.map(\.name) == ["Cocina"])
            #expect($0.first?.children?.first?.count?.stockEntries == 2)
            #expect($0.first?.children?.first?.children == [])
        }
        answer("location.create", Procedures.Location.create, CreateLocationInput(name: "Cajón", parentId: id(14))) {
            #expect($0.name == "Cajón")
            #expect($0.parentId == id(14))
        }
        answer("location.update", Procedures.Location.update,
               UpdateLocationInput(id: id(52), name: "Cajón de verduras", parentId: id(15))) {
            #expect($0.name == "Cajón de verduras")
            #expect($0.parentId == id(15))
        }
        done("location.delete", Procedures.Location.delete, ByID(id: id(52)))
    }

    @List static var inventory: [Capture] {
        answer("inventory.getStockOverview", Procedures.Inventory.getStockOverview, StockOverviewInput()) {
            #expect($0.total == 3)
            #expect($0.pageCount == 1)
            #expect($0.products.map(\.totalStock) == [4, 3.5, 0])
            #expect($0.products.map(\.onListQuantity) == [1, 0, 1.5])
            #expect($0.products.map(\.isLowStock) == [false, false, true])
        }
        answer("inventory.addStock", Procedures.Inventory.addStock,
               Replayed(AddStockInput(productId: id(7), quantity: 1, unit: "l", expirationDate: date("2030-01-01T10:00:00.000Z"),
                                      locationId: id(14), note: "Oferta", price: 0.95, storeId: id(12)), replay: replay(4))) {
            #expect($0.operationType == .purchase)
            #expect($0.remaining == 1)
            #expect($0.expirationDate == date("2030-01-01T10:00:00.000Z"))
            #expect($0.location?.name == "Nevera")
            #expect($0.product?.minStock == 2.5)
        }
        answer("inventory.consumeStock", Procedures.Inventory.consumeStock,
               Replayed(ConsumeStockInput(productId: id(7), quantity: 2.25, unit: "l"), replay: replay(5))) {
            #expect($0.map(\.quantity) == [-1, -1.25])
            #expect($0.map(\.batchId) == [id(13), id(17)])
            #expect($0.allSatisfy { $0.operationType == .consume && $0.remaining == nil })
        }
        answer("inventory.adjustStock", Procedures.Inventory.adjustStock,
               AdjustStockInput(productId: id(7), quantity: 1.5, unit: "l", reason: "Recuento", expectedStock: 2.25)) {
            #expect($0.map(\.quantity) == [1.5])
            #expect($0.first?.operationType == .adjust)
            #expect($0.first?.note == "Recuento")
        }
        answer("inventory.adjustStock.down", Procedures.Inventory.adjustStock,
               AdjustStockInput(productId: id(7), quantity: -2.75, unit: "l", reason: "Recuento", expectedStock: 3.75)) {
            #expect($0.map(\.quantity) == [-0.25, -1, -1, -0.5])
        }
        answer("inventory.getStockHistory", Procedures.Inventory.getStockHistory, StockHistoryInput(productId: id(7), limit: 100)) {
            #expect($0.entries.map(\.operationType) == [.adjust, .purchase, .consume, .purchase])
            #expect($0.entries.map(\.remaining) == [1, 1, nil, 1.5])
            #expect($0.entries.first?.createdAt == date("2026-02-04T10:00:00.000Z"))
            #expect($0.nextCursor == nil, "a null tagged `undefined`")
        }
        answer("inventory.getStockHistory.page", Procedures.Inventory.getStockHistory, StockHistoryInput(productId: id(7), limit: 1)) {
            #expect($0.entries.count == 1)
            #expect($0.nextCursor == id(16))
        }
        answer("inventory.getExpiringItems", Procedures.Inventory.getExpiringItems, ExpiringInput(days: 7)) {
            #expect($0.map(\.quantity) == [1.5, 1])
            #expect($0.map(\.daysUntilExpiry) == [2, 6])
            #expect($0.map(\.isExpiringSoon) == [true, false])
            #expect($0.first?.product.name == "Leche entera")
        }
        answer("inventory.getExpiredItems", Procedures.Inventory.getExpiredItems, ExpiredInput()) {
            #expect($0.map(\.daysExpired) == [3])
            #expect($0.first?.daysUntilExpiry == nil)
        }
    }

    @List static var shopping: [Capture] {
        answer("shopping.list", Procedures.Shopping.list, ShoppingListQuery(), spelledOut: ["includeCompleted": false]) {
            #expect($0.map(\.name) == ["Lista automática - Stock bajo", "Ferretería", "Compra semanal"])
            #expect($0.map(\.isAutoGenerated) == [true, false, false])
            #expect($0.first?.items.map(\.quantity) == [1.5])
        }
        answer("shopping.getById", Procedures.Shopping.getById, ByID(id: id(33))) {
            #expect($0.name == "Compra semanal")
            #expect($0.items.map(\.product.name).prefix(2) == ["Tomate", "Garbanzos"])
            #expect($0.items.map(\.store?.name).prefix(2) == ["Frutería", nil])
            #expect($0.items.map(\.unit).prefix(2) == ["kg", nil])
        }
        answer("shopping.create", Procedures.Shopping.create, CreateShoppingListInput(name: "Cena")) {
            #expect($0.name == "Cena")
            #expect($0.items == [])
        }
        done("shopping.delete", Procedures.Shopping.delete, ByID(id: id(46)))
        answer("shopping.addItem", Procedures.Shopping.addItem,
               Replayed(AddShoppingItemInput(shoppingListId: id(33), productId: id(8), quantity: 0.5, unit: "kg", storeId: id(10)),
                        replay: replay(1))) {
            #expect($0.quantity == 0.5)
            #expect($0.storeId == id(10))
            #expect($0.store == nil)
            #expect($0.product.name == "Tomate")
        }
        answer("shopping.updateItem", Procedures.Shopping.updateItem,
               Replayed(UpdateShoppingItemInput(id: id(35), isChecked: true), replay: replay(2))) {
            #expect($0.isChecked)
            #expect($0.checkedAt != nil)
        }
        done("shopping.removeItem", Procedures.Shopping.removeItem, Replayed(ByID(id: id(31)), replay: replay(3)))
        answer("shopping.generateFromLowStock", Procedures.Shopping.generateFromLowStock) {
            #expect($0?.isAutoGenerated == true)
            #expect($0?.items.map(\.product.name) == ["Leche entera"])
        }
        answer("shopping.getBuyList", Procedures.Shopping.getBuyList) {
            #expect($0.count == 4)
            #expect($0.first == BuyListRow(id: id(34), name: "Tomate", quantity: 1.5, unit: "kg", productId: id(8), listId: id(33),
                                           listName: "Compra semanal", stock: 0, minStock: 1))
            #expect($0.dropFirst().first?.unit == "unit", "the product's, for an item without one")
        }
        answer("shopping.getAutoList", Procedures.Shopping.getAutoList) {
            #expect($0?.items.map(\.product.name) == ["Tomate"])
            #expect($0?.createdAt == date("2026-03-03T10:00:00.000Z"))
        }
        answer("shopping.getAutoList.none", Procedures.Shopping.getAutoList) { #expect($0 == nil) }
    }

    @List static var receipt: [Capture] {
        answer("receipt.list", Procedures.Receipt.list, ReceiptListInput(limit: 50)) {
            #expect($0.items.map(\.status) == [.processing, .needsReview, .applied])
            #expect($0.items.map(\.count?.items) == [0, 4, 3])
            #expect($0.items.map(\.totalAmount) == [nil, 5.35, 2.8])
            #expect($0.items.map(\.store?.name) == [nil, "Mercadona", "Mercadona"])
            #expect($0.nextCursor == nil)
        }
        answer("receipt.list.page", Procedures.Receipt.list, ReceiptListInput(limit: 1)) { #expect($0.nextCursor == id(21)) }
        answer("receipt.getStatus", Procedures.Receipt.getStatus, ReceiptIDInput(receiptId: id(22))) {
            #expect($0.status == .needsReview)
            #expect($0.progress == .init(total: 4, processed: 3))
        }
        answer("receipt.getImage", Procedures.Receipt.getImage, ReceiptIDInput(receiptId: id(22))) {
            #expect($0.hasPrefix("data:image/jpeg;base64,/9j/"))
        }
        answer("receipt.getReceiptWithItems", Procedures.Receipt.getReceiptWithItems, ReceiptIDInput(receiptId: id(22))) {
            #expect($0.items.map(\.matchStatus) == [.pending, .autoMatched, .userConfirmed, .skipped])
            #expect($0.items.map(\.parsedPrice) == [1.95, 0.85, 2.1, nil])
            #expect($0.items.map(\.matchConfidence) == [nil, 0.98, 1, nil])
            #expect($0.items.first?.candidates == [MatchCandidate(productId: id(7), name: "Leche entera", similarity: 0.69)])
            #expect($0.ticketQuad == [[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]])
            #expect($0.printedArticles == 4)
            #expect($0.purchaseDate == date("2026-04-01T10:00:00.000Z"))
        }
        answer("receipt.getReceiptWithItems.processing", Procedures.Receipt.getReceiptWithItems, ReceiptIDInput(receiptId: id(21))) {
            #expect($0.status == .processing)
            #expect($0.items == [])
            #expect($0.ticketQuad == nil)
        }
        answer("receipt.confirmItem.match", Procedures.Receipt.confirmItem,
               ReceiptItemMatch(receiptItemId: id(23), action: .match(productId: id(7)))) { #expect($0.success) }
        answer("receipt.confirmItem.create", Procedures.Receipt.confirmItem,
               ReceiptItemMatch(receiptItemId: id(24), action: .create(customName: "Garbanzos cocidos"))) { #expect($0.success) }
        answer("receipt.confirmItem.skip", Procedures.Receipt.confirmItem,
               ReceiptItemMatch(receiptItemId: id(26), action: .skip)) { #expect($0.success) }
        done("receipt.updateItem", Procedures.Receipt.updateItem,
             UpdateReceiptItemInput(receiptItemId: id(23), name: "Leche entera", price: 1.95, quantity: 2))
        done("receipt.removeItem", Procedures.Receipt.removeItem, ReceiptItemIDInput(receiptItemId: id(54)))
        answer("receipt.addItem", Procedures.Receipt.addItem,
               AddReceiptItemInput(receiptId: id(22), name: "Pan", price: 1.1, quantity: 1)) { #expect($0.id == id(54)) }
        done("receipt.updateDetails", Procedures.Receipt.updateDetails,
             UpdateReceiptDetailsInput(receiptId: id(22), storeId: id(12), purchaseDate: date("2026-04-01T10:00:00.000Z"), totalAmount: 5.35))
        done("receipt.confirmAll", Procedures.Receipt.confirmAll, ConfirmReceiptInput(receiptId: id(22), items: [
            ReceiptItemMatch(receiptItemId: id(23), action: .match(productId: id(7))),
            ReceiptItemMatch(receiptItemId: id(24), action: .create(customName: "Garbanzos cocidos")),
            ReceiptItemMatch(receiptItemId: id(26), action: .skip),
            ReceiptItemMatch(receiptItemId: id(25), action: .match(productId: id(8))),
        ]))
        answer("receipt.applyReceipt", Procedures.Receipt.applyReceipt, ReceiptIDInput(receiptId: id(22))) {
            #expect($0 == AppliedReceipt(stockEntriesCreated: 3, priceRecordsCreated: 3))
        }
        answer("receipt.getAppliedSummary", Procedures.Receipt.getAppliedSummary, ReceiptIDInput(receiptId: id(20))) {
            #expect($0.receipt.status == .applied)
            #expect($0.receipt.count?.items == 3)
            #expect($0.itemsAdded == 1)
            #expect($0.pricesRecorded == 1)
            #expect($0.linesNotApplied == 1)
            #expect($0.totalAmount == 2.8)
            #expect($0.items.map(\.stockEntry?.quantity) == [1, nil], "the second is a null tagged `undefined`")
            #expect($0.items.map(\.priceRecord?.price) == [2.8, nil])
            #expect($0.items.first?.priceRecord?.store.name == "Mercadona")
        }
    }

    @List static var store: [Capture] {
        answer("store.list", Procedures.Store.list, StoreQuery(), spelledOut: ["limit": 100]) {
            #expect($0.map(\.name) == ["Frutería", "Mercadona"])
            #expect($0.map(\.address) == [nil, "Calle Mayor 1"])
        }
        answer("store.create", Procedures.Store.create, CreateStoreInput(name: "Panadería", address: "Plaza 2")) {
            #expect($0 == Store(id: id(53), name: "Panadería", address: "Plaza 2"))
        }
        answer("store.update", Procedures.Store.update, UpdateStoreInput(id: id(53), name: "Panadería Sol", address: "Plaza 3")) {
            #expect($0 == Store(id: id(53), name: "Panadería Sol", address: "Plaza 3"))
        }
        done("store.delete", Procedures.Store.delete, ByID(id: id(53)))
    }

    @List static var price: [Capture] {
        answer("price.getHistory", Procedures.Price.getHistory, PriceHistoryInput(productId: id(7), days: 3650)) {
            #expect($0.map(\.price) == [1.95, 1.2])
            #expect($0.map(\.unitPrice) == [0.975, 1.2])
            #expect($0.first?.recordedAt == date("2026-02-01T10:00:00.000Z"))
        }
        answer("price.getLatestPrices", Procedures.Price.getLatestPrices, ProductIDInput(productId: id(7))) {
            #expect($0.map(\.store.name) == ["Frutería", "Mercadona"])
            #expect($0.first?.currency == "EUR")
        }
        answer("price.getProductPrices", Procedures.Price.getProductPrices, ProductPricesInput()) {
            #expect($0.map { $0.priceRecords?.map(\.price) } == [[1.2], [], [2.8]])
        }
        answer("data.exportHousehold", Procedures.Data.exportHousehold) {
            #expect($0["formatVersion"] == 1)
            guard case .array(let products)? = $0["products"] else { Issue.record("no products"); return }
            #expect(products.count == 3)
            #expect(products.contains { $0["minStock"] == "2.5" }, "the exact decimals, as strings, as the web's file has them")
        }
    }

    @List static var refusals: [Capture] {
        refusal("error.401", TRPCError(code: "UNAUTHORIZED", httpStatus: 401, message: "Not signed in", path: "auth.me"))
        refusal("error.403", TRPCError(code: "FORBIDDEN", httpStatus: 403, message: "A KITCHEN account may not change household data",
                                       path: "inventory.addStock"))
        refusal("error.403.registration-closed", TRPCError(
            code: "FORBIDDEN", httpStatus: 403, message: "Registration is closed on this instance. Ask a household admin to add you", path: "auth.register"))
        refusal("error.409", TRPCError(code: "CONFLICT", httpStatus: 409, message: "Not enough stock available", path: "inventory.consumeStock"))
        refusal("error.429", TRPCError(code: "TOO_MANY_REQUESTS", httpStatus: 429, message: "Too many registrations from this address. Try again in a little while.",
                                       path: "auth.register", retryAfter: 3600))
    }
}
