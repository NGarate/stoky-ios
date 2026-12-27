import Foundation
import StokyAPI
import Testing
@testable import StokyCore

struct ReceiptsStatusTests {
    let spain = Locale(identifier: "es_ES")
    /// The key, and the count where there is one.
    static func key(_ key: String, _ arguments: MessageFormat.Arguments) -> String {
        arguments.isEmpty ? key : "\(key) \(arguments.map { "\($0)=\($1)" }.sorted().joined(separator: " "))"
    }

    @Test func aRowLeadsToWhereItsReceiptIs() {
        let expected: [(ReceiptStatus, ReceiptStatus.Destination)] = [
            (.uploading, .wait), (.processing, .wait), (.parsed, .wait),
            (.needsReview, .review), (.confirmed, .review), (.failed, .review), (.applied, .applied),
        ]
        for (status, destination) in expected { #expect(status.destination == destination, "\(status)") }
    }

    @Test func sixStepsAndFailedOnNone() {
        #expect(ReceiptStatus.uploading.step == 1)
        #expect(ReceiptStatus.needsReview.step == 4)
        #expect(ReceiptStatus.applied.step == 6)
        #expect(ReceiptStatus.failed.step == nil)
        #expect(ReceiptStatus.needsReview.stepKey == "receipts.steps.needs_review")
    }

    @Test func theBadgeCountsLinesOnlyWhenThereAreAny() throws {
        func label(_ status: ReceiptStatus, _ processed: Int, _ total: Int) throws -> String {
            let progress = try JSONDecoder().decode(ReceiptStatusReport.Progress.self,
                                                    from: Data(#"{"total":\#(total),"processed":\#(processed)}"#.utf8))
            return status.label(progress, Self.key)
        }
        #expect(try label(.processing, 0, 0) == "receipts.status.processing")
        #expect(try label(.needsReview, 3, 4) == "receipts.status.needs_review (3/4)")
        #expect(try label(.applied, 4, 4) == "receipts.status.applied")
    }

    @Test func aRowSaysWhichDateItShows() throws {
        let rows = try captured(Procedures.Receipt.list).items.map {
            ReceiptsRow($0, Self.key, locale: spain, timeZone: .gmt)
        }
        #expect(rows[0].title == "receipts.storeUnknown")
        #expect(rows[0].details == [.init(label: "receipts.uploadedAt", value: "2 de abril de 2026")])
        #expect(rows[1].title == "Mercadona")
        #expect(rows[1].details.map(\.label) == ["receipts.purchaseDate", "receipts.totalAmount", "receipts.items"])
        #expect(rows[1].details[0].value == "1 de abril de 2026")
        #expect(rows[1].details[2].value == "receipts.itemCount count=4")
    }

    /// Read off the paper and kept as its UTC midnight: west of Greenwich that
    /// instant is still the day before.
    @Test func theDayOfTheShoppingIsTheOneOnThePaper() throws {
        var receipt = try captured(Procedures.Receipt.list).items[1]
        receipt.purchaseDate = Date(timeIntervalSince1970: 1_775_001_600)
        let row = ReceiptsRow(receipt, Self.key, locale: spain, timeZone: TimeZone(identifier: "America/New_York")!)
        #expect(row.details[0].value == "1 de abril de 2026")

        let newYork = TimeZone(identifier: "America/New_York")!
        var summary = try captured(Procedures.Receipt.getAppliedSummary)
        summary.receipt.purchaseDate = receipt.purchaseDate
        #expect(summary.dateText(Self.key, locale: spain, timeZone: newYork) == "1 de abril de 2026")
    }
}

struct ReceiptsAppliedTests {
    let spain = Locale(identifier: "es_ES")
    let summary: AppliedSummary

    init() throws { summary = try captured(Procedures.Receipt.getAppliedSummary) }

    @Test func aLineSaysWhatItWrote() throws {
        let line = try #require(summary.items.first)
        #expect(line.appliedName(ReceiptsStatusTests.key) == "Tomate")
        #expect(line.appliedAmount(ReceiptsStatusTests.key)?.hasSuffix("kg") == true)
        #expect(line.appliedPrice(ReceiptsStatusTests.key, locale: spain).hasPrefix("receipts.applied.itemPrice price=2,80"))
    }

    @Test func aLineWithoutStockOrPriceOrNameStillReads() throws {
        var line = try #require(summary.items.first)
        line.stockEntry = nil
        line.priceRecord = nil
        line.matchedProduct = nil
        line.parsedName = ""
        line.rawText = "LECHE 1,95"
        #expect(line.appliedAmount(ReceiptsStatusTests.key) == nil)
        #expect(line.appliedPrice(ReceiptsStatusTests.key) == "receipts.applied.itemPriceNone")
        #expect(line.appliedName(ReceiptsStatusTests.key) == "LECHE 1,95")
        line.rawText = ""
        #expect(line.appliedName(ReceiptsStatusTests.key) == "receipts.applied.itemFallbackName")
    }

    @Test func whatTheReceiptDoesNotSayIsSaid() {
        var summary = summary
        summary.receipt.purchaseDate = nil
        summary.totalAmount = nil
        #expect(summary.dateText(ReceiptsStatusTests.key) == "receipts.applied.dateUnknown")
        #expect(summary.totalText(ReceiptsStatusTests.key) == "receipts.applied.totalUnknown")
    }
}
