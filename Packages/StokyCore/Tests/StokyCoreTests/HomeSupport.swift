import Foundation
import StokyAPI
@testable import StokyCore

private let strings: JSONValue? = {
    var root = URL(filePath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let file = root.appending(path: "App/Resources/Localizable.xcstrings")
    return (try? JSONValue.parse(Data(contentsOf: file)))?["strings"]
}()

/// The web's Spanish, as the app reads it. A key that is not there comes back.
func inSpanish(_ key: String, _ arguments: MessageFormat.Arguments) -> String {
    MessageFormat.format(strings?[key]?["localizations"]?["es"]?["stringUnit"]?["value"]?.stringValue ?? key, arguments)
}

/// A row of `getStockOverview`; the captured one has every column.
func stockRow(_ id: String, total: Double, minimum: Double?, onList: Double = 0, unit: String = "paquete") throws -> StockOverviewRow {
    var row = try captured(Procedures.Inventory.getStockOverview).products[0]
    (row.id, row.name, row.defaultUnit) = (id, id, unit)
    (row.totalStock, row.minStock, row.onListQuantity) = (total, minimum, onList)
    return row
}

func overview(_ rows: [StockOverviewRow]) throws -> StockOverview {
    var overview = try captured(Procedures.Inventory.getStockOverview)
    overview.products = rows
    return overview
}

func queued(_ path: String, _ input: JSONValue) -> QueuedOperation {
    QueuedOperation(path: path, input: input, householdId: "h1", labelKey: "offline.change", labelValues: [:])
}
