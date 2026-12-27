import StokyAPI

/// Compra (`src/app/(dashboard)/shopping/page.tsx`): what is on every list,
/// with what has not been sent yet folded on, split by whether it is ticked.
public struct ShoppingBuy {
    public let toBuy: [Projected<BuyListRow>]
    public let trolley: [Projected<BuyListRow>]

    public init(_ rows: [BuyListRow], pending: [QueuedOperation]) {
        let rows = Projection.buyList(rows, pending: pending)
        toBuy = rows.filter { !$0.row.isChecked }
        trolley = rows.filter(\.row.isChecked)
    }

    /// Under the name: how much there is at home, in words.
    public static func detail(_ item: Projected<BuyListRow>, _ text: Quantity.Translate) -> String {
        if item.addition != nil { return text("shopping.notSentYet", [:]) }
        let row = item.row
        guard let minimum = row.minStock else {
            return text(row.stock == 0 ? "shopping.stockNone" : "shopping.stockUnknown", [:])
        }
        if row.stock <= 0 { return text("shopping.stockNone", [:]) }
        return text("shopping.stockOf", ["stock": row.stock, "minimum": minimum,
                                         "unit": Quantity.unit(row.unit, count: minimum, text)])
    }

    /// Where "Añadir a la lista" goes: the only open list, or nil for the
    /// lists, which is never wrong while they are not known.
    public static func onlyList(of lists: [ShoppingList]?) -> String? {
        lists?.count == 1 ? lists?.first?.id : nil
    }
}

extension AccountSession {
    /// A tap on a row of Compra.
    public func toggle(_ item: Projected<BuyListRow>) {
        guard item.addition == nil else { return }
        setBought(item.id, named: item.row.name, !item.row.isChecked)
    }

    /// Says nothing: the row shows it, and tapping again takes it back.
    func setBought(_ id: String, named name: String, _ isBought: Bool) {
        write(Procedures.Shopping.updateItem, UpdateShoppingItemInput(id: id, isChecked: isBought),
              isBought ? "offline.tickedOff" : "offline.untickedOff", ["name": .string(name)], undo: false)
    }
}
