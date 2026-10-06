import Foundation
import StokyAPI

/// `stoky/src/lib/offline/project.ts`: what the screens show while ops wait.
/// Server rows plus the pending deltas, so a consume tapped in the kitchen
/// with no signal lowers the number on the shelf before the server knows.
public enum Projection {
    /// Stock totals by product id after the pending adds and consumes.
    public static func stockTotals(_ totals: [String: Double], pending: [QueuedOperation]) -> [String: Double] {
        var result = totals
        for op in pending {
            guard let productId = op.input["productId"]?.stringValue,
                  let quantity = op.input["quantity"]?.numberValue else { continue }
            let unit = op.input["unit"]?.stringValue ?? ""
            let canonical = Units.canonicalCount(quantity: quantity, unit: unit).quantity
            switch op.path {
            case "inventory.addStock": result[productId, default: 0] += canonical
            case "inventory.consumeStock": result[productId, default: 0] -= canonical
            default: continue
            }
        }
        return result
    }

    /// Products with a scan or an add still pending, to mark the row.
    public static func pendingProductIds(_ pending: [QueuedOperation]) -> Set<String> {
        Set(pending.compactMap { $0.input["productId"]?.stringValue })
    }
}
