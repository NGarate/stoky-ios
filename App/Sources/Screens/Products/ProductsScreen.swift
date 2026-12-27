import StokyAPI
import StokyCore
import SwiftUI

/// The catalogue, the second view of Inventario
/// (`src/app/(dashboard)/products/page.tsx`).
struct ProductsScreen: View {
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var list = Loader(Procedures.Product.list, ProductListInput(limit: 100))

    private var title: String { Messages.text("inventory.title") }

    var body: some View {
        PageScaffold(title: title, primaryAction: create, onRefresh: { await list.refresh() }) {
            SyncBanner()
            PageHeader(title: title) {
                SectionViews(current: .products)
            } actions: {
                Button(Messages.text("products.list.scan")) { navigator.push(.scan) }
                    .buttonStyle(.stoky(.outline, fullWidth: true))
            }
            if let page = list.value {
                ProductsUpdatedLine(loader: list)
                if page.nextCursor != nil {
                    Text(Messages.text("products.list.truncated", ["count": page.products.count]))
                        .font(.stokySmall)
                        .foregroundStyle(Color.stokyMutedForeground)
                        .productsPanel()
                }
                if page.products.isEmpty { empty }
                ForEach(page.products) { product in row(product) }
            } else {
                PageState(phase: list.phase) { Task { await list.refresh() } }
            }
        }
        .task(id: list.trigger(reads)) { await list.load(from: reads) }
    }

    private var create: PrimaryAction {
        PrimaryAction(title: Messages.text("products.list.createAction")) { navigator.push(.newProduct()) }
    }

    private var empty: some View {
        EmptyState(title: Messages.text("products.noProducts"), message: Messages.text("products.addFirst")) {
            Button(Messages.text("products.list.new")) { navigator.push(.newProduct()) }
                .buttonStyle(.stoky(.outline))
            Button(Messages.text("products.list.scan")) { navigator.push(.scan) }
                .buttonStyle(.stoky(.outline))
        }
    }

    private func row(_ product: Product) -> some View {
        let total = product.totalStock ?? 0
        let state = Stock.state(total: total, minStock: product.minStock)
        return ItemRow(title: product.name, meta: [
            RowMeta(label: Messages.text("products.list.stockHeader"),
                    value: Quantity.text(total, product.defaultUnit, Messages.text), tone: state.tone),
            RowMeta(label: Messages.text("products.list.brandHeader"), value: product.brand ?? "-"),
            RowMeta(label: Messages.text("products.list.categoryHeader"),
                    value: product.category ?? Messages.text("products.list.noCategory")),
        ]) {
            StockStatusBadge(state: state)
        } actions: {
            action("products.list.actionAdjust", product, .adjustStock(productId: product.id))
            action("products.list.actionHistory", product, .stockHistory(productId: product.id))
            action("products.list.actionPrices", product, .priceHistory(productId: product.id))
        } onOpen: {
            navigator.push(.product(id: product.id))
        }
    }

    /// Named with its product for VoiceOver: "Ajustar" alone, twenty times
    /// over, says nothing about which.
    private func action(_ key: String, _ product: Product, _ route: Route) -> some View {
        let label = Messages.text(key)
        return Button(label) { navigator.push(route) }
            .buttonStyle(.stoky(.outline, size: .small))
            .accessibilityLabel(Text("\(label) \(Messages.text("products.list.actionOf", ["name": product.name]))"))
    }
}
