import StokyAPI
import StokyCore
import SwiftUI

/// Why the number is what it is
/// (`src/app/(dashboard)/products/[id]/history/page.tsx`).
struct StockHistoryScreen: View {
    @Environment(ReadCache.self) private var reads
    @State private var product: Loader<ByID, Product>
    @State private var history: Loader<StockHistoryInput, StockHistoryPage>

    init(productId: String) {
        _product = State(initialValue: Loader(Procedures.Product.getById, ByID(id: productId)))
        _history = State(initialValue: Loader(
            Procedures.Inventory.getStockHistory, StockHistoryInput(productId: productId, limit: 100), paging: .stockHistory))
    }

    private var title: String {
        guard let name = product.value?.name, history.value != nil else { return Messages.text("products.history.title") }
        return Messages.text("products.history.titleOf", ["name": name])
    }

    var body: some View {
        PageScaffold(title: title, width: .detail, onRefresh: { await refresh() }) {
            SyncBanner()
            if let product = product.value, let page = history.value {
                PageHeader(title: title, intro: Messages.text("products.history.intro"))
                ProductsUpdatedLine(loader: history)
                content(product, StockLedger(newestFirst: page.entries, totalNow: product.totalStock ?? 0))
            } else {
                PageHeader(title: title)
                if product.isNotFound || history.isNotFound {
                    EmptyState(title: Messages.text("products.detail.notFoundTitle"),
                               message: Messages.text("products.history.errorNotFound"))
                } else {
                    // The product first: without one there is no history to wait for.
                    PageState(phase: product.value == nil ? product.phase : history.phase) { Task { await refresh() } }
                }
            }
        }
        .task(id: product.trigger(reads)) { await product.load(from: reads) }
        .task(id: history.trigger(reads)) { await history.load(from: reads) }
    }

    private func refresh() async {
        async let detail: Void = product.refresh()
        async let ledger: Void = history.refresh()
        _ = await (detail, ledger)
    }

    @ViewBuilder private func content(_ product: Product, _ ledger: StockLedger) -> some View {
        let now = product.totalStock ?? 0
        Text(Messages.text("products.history.currentTotal", [
            "stock": now, "unit": Quantity.unit(product.defaultUnit, count: now, Messages.text),
        ]))
        .font(.stokyBodyMedium)
        .foregroundStyle(Color.stokyForeground)
        if ledger.lines.isEmpty {
            Text(Messages.text("products.history.empty"))
                .font(.stokyBody)
                .foregroundStyle(Color.stokyMutedForeground)
                .productsPanel()
        } else {
            StockChart(lines: ledger.lines, summary: summary(ledger, unit: product.defaultUnit)).productsPanel()
            ForEach(ledger.lines) { line in row(line, unit: product.defaultUnit) }
            if history.hasMore { more }
        }
    }

    private func summary(_ ledger: StockLedger, unit: String) -> String {
        let values = ledger.summary(unit: unit, Messages.text) { Dates.day($0, .short) }
        return Messages.app("products.chartSummary", values ?? [:])
    }

    private func row(_ line: StockLedger.Line, unit: String) -> some View {
        ItemRow(title: Dates.day(line.entry.createdAt, .short), meta: [
            RowMeta(label: Messages.text("products.history.typeHeader"),
                    value: Messages.text("products.history.op\(line.entry.operationType.rawValue)")),
            RowMeta(label: Messages.text("products.history.changeHeader"), value: line.change(Messages.text)),
            RowMeta(label: Messages.text("products.history.locationHeader"),
                    value: line.entry.location?.name ?? Messages.text("products.history.noLocation")),
            RowMeta(label: Messages.text("products.history.totalHeader"), value: Quantity.text(line.total, unit, Messages.text)),
        ])
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button(Messages.text(history.isLoadingMore ? "products.history.loadingMore" : "products.history.loadMore")) {
                Task { await history.loadMore() }
            }
            .buttonStyle(.stoky())
            .disabled(history.isLoadingMore)
            // Beside the button too: the line at the top is a hundred rows away.
            ProductsStatusLine(text: history.couldNotRefresh ? Messages.text("household.loadFailedTitle") : nil)
        }
    }
}
