import SwiftUI

/// The two views of a section, for the `views` of its `PageHeader`
/// (`src/components/dashboard/SectionViews.tsx`): Existencias and Productos,
/// Listas and Precios. Going from one to the other is not a step forward.
struct SectionViews: View {
    /// The route of the screen that draws it.
    let current: Route
    @Environment(Navigator.self) private var navigator

    var body: some View {
        ViewSwitch(
            label: Messages.text("navigation.viewsOf", ["section": Messages.text(sectionKey)]),
            choices: choices,
            selection: Binding(get: { current }, set: { navigator.replace(current, with: $0) }))
    }

    private var isShopping: Bool { current == .shopping || current == .prices }

    private var sectionKey: String {
        isShopping ? "navigation.shoppingShort" : "navigation.inventory"
    }

    private var choices: [Choice<Route>] {
        if isShopping {
            return [
                Choice(.shopping, Messages.text("navigation.listsView")),
                Choice(.prices, Messages.text("navigation.prices")),
            ]
        }
        return [
            // Filtered or not, it is the same view.
            Choice(current == .products ? .inventory() : current, Messages.text("navigation.stockView")),
            Choice(.products, Messages.text("navigation.products")),
        ]
    }
}
