import StokyAPI
import StokyCore
import SwiftUI

/// Precios, the second view of Compra (`src/app/(dashboard)/prices/page.tsx`).
struct PricesScreen: View {
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var prices = Loader(Procedures.Price.getProductPrices, ProductPricesInput(), keepsPrevious: true)
    @State private var search = ""

    var body: some View {
        PageScaffold(title: Messages.text("prices.title"), onRefresh: { await prices.refresh() }) {
            SyncBanner()
            PageHeader(title: Messages.text("shopping.shopTitle")) { SectionViews(current: .prices) }
            // Over every state: a search that failed is still there to be changed.
            Field(label: Messages.text("common.search")) {
                TextField("", text: $search, prompt: .placeholder(Messages.text("products.searchPlaceholder")))
                    .stokyInput()
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .onChange(of: search) { prices.input.search = search.isEmpty ? nil : search }
            if let products = prices.value {
                if products.isEmpty {
                    empty
                } else {
                    // Straight into the scaffold's lazy column: each row asks when it is seen.
                    ForEach(products) { PriceRow($0) }
                }
            } else {
                PageState(phase: prices.phase) { Task { await prices.refresh() } }
            }
        }
        .task(id: prices.trigger(reads)) { await prices.load(from: reads) }
    }

    @ViewBuilder private var empty: some View {
        if search.isEmpty {
            EmptyState(title: Messages.text("prices.emptyTitle"), message: Messages.text("prices.emptyBody")) {
                Button(Messages.text("inventory.addStock")) { navigator.push(.moveStock(.add)) }
                    .buttonStyle(.stoky())
                Button(Messages.text("receipts.upload")) { navigator.push(.uploadReceipt()) }
                    .buttonStyle(.stoky(.outline))
            }
        } else {
            EmptyState(title: Messages.text("prices.searchEmpty", ["search": search])) {
                Button(Messages.text("inventory.searchClear")) { search = "" }
                    .buttonStyle(.stoky(.outline))
            }
        }
    }
}

private struct PriceRow: View {
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var latest: Loader<ProductIDInput, [PriceRecord]>
    private let product: Product

    init(_ product: Product) {
        self.product = product
        _latest = State(initialValue: Loader(Procedures.Price.getLatestPrices, ProductIDInput(productId: product.id)))
    }

    var body: some View {
        ItemRow(title: product.name, meta: [
            RowMeta(label: Messages.text("products.list.categoryHeader"),
                    value: product.category ?? Messages.text("products.list.noCategory")),
            RowMeta(label: Messages.text("products.lastPrice"), value: Prices.last(of: product, Messages.text)),
        ]) {
            best
        } onOpen: {
            navigator.push(.priceHistory(productId: product.id))
        }
        .task(id: latest.trigger(reads)) { await latest.load(from: reads) }
    }

    /// `BestPriceIndicator`. In ink: being the cheapest is not a state.
    @ViewBuilder private var best: some View {
        if let record = Prices.ranked(latest.value ?? []).first, let price = Prices.perUnit(record, Messages.text) {
            FlowLayout {
                Text("\(Messages.text("prices.bestPrice")):").foregroundStyle(Color.stokyMutedForeground)
                Text(price).fontWeight(.medium).foregroundStyle(Color.stokyForeground)
                Text(Messages.text("prices.atStore", ["store": record.store.name])).foregroundStyle(Color.stokyMutedForeground)
            }
            .font(.stokySmall)
            .accessibilityElement(children: .combine)
        }
    }
}
