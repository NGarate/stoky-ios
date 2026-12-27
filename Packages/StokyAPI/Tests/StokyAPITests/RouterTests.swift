import Foundation
import Testing
@testable import StokyAPI

/// What no capture of the server shows: `ContractTests` reads those.
struct RouterTests {
    /// Reading a photograph and Open Food Facts are what the captures leave out.
    @Test func whatNeedsAnotherServiceToAnswer() async throws {
        let read = try await ScriptedTransport(json: #"{"text":"PAN 1,10","line":{"name":"Pan","price":null,"quantity":1}}"#,
                                               values: #"{"line.price":["undefined"]}"#)
            .client.call(Procedures.Receipt.readRegion, ReceiptRegionInput(receiptId: "r", quad: [[0, 0], [1, 0], [1, 1], [0, 1]]))
        #expect(read.line == .init(name: "Pan", price: nil, quantity: 1))

        let scans = try [#"{"product":null,"source":"not_found"}"#, #"{"product":null,"source":"open_food_facts"}"#]
            .map { try Procedures.Product.scanBarcode.decode(.parse(Data($0.utf8))) }
        #expect(scans.map(\.source) == [.notFound, .openFoodFacts])
    }

    /// The web reads it as the default too, and `auth.me` must not fail for it.
    @Test func anUnknownSnackbarDurationIsTheDefault() throws {
        #expect(try JSONDecoder().decode([SnackbarDuration].self, from: Data(#"["long","eternal"]"#.utf8)) == [.long, .default])
    }

    /// `QUEUEABLE` in `stoky/src/lib/offline/queue.ts`.
    @Test func whatMayBeQueued() {
        #expect(Procedures.queueable == [
            "inventory.addStock": ["expirationDate"], "inventory.consumeStock": ["expirationDate"],
            "shopping.addItem": [], "shopping.updateItem": [], "shopping.removeItem": [], "product.resolveScan": [],
        ])
    }
}
