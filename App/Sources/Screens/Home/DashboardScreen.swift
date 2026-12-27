import StokyAPI
import StokyCore
import SwiftUI

/// Inicio (`src/app/(dashboard)/dashboard/page.tsx`): what somebody came to
/// do, then what is running out and what is about to go off.
struct DashboardScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var restock = Loader(Procedures.Inventory.getStockOverview, HomeRestock.question)
    @State private var expiring = Loader(Procedures.Inventory.getExpiringItems, HomeExpiry.question)
    @State private var expired = Loader(Procedures.Inventory.getExpiredItems, ExpiredInput())

    var body: some View {
        PageScaffold(title: Messages.text("dashboard.title"), width: .screen, onRefresh: { await refresh() }) {
            SyncBanner()
            PageHeader(title: Messages.text("dashboard.title"), intro: Messages.text("dashboard.intro"))
            // The restock list is the page; the expiry section answers for itself.
            if let overview = restock.value {
                if restock.couldNotRefresh, let at = restock.fetchedAt {
                    note(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                }
                quickActions
                restockSection(HomeRestock(overview, pending: session.queue.state.pending))
                expirySection
            } else {
                PageState(phase: restock.phase) { Task { await restock.refresh() } }
            }
        }
        .task(id: restock.trigger(reads)) { await restock.load(from: reads) }
        .task(id: expiring.trigger(reads)) { await expiring.load(from: reads) }
        .task(id: expired.trigger(reads)) { await expired.load(from: reads) }
    }

    /// Together: without a server each one takes its time to give up.
    private func refresh() async {
        async let first: Void = restock.refresh()
        async let second: Void = expiring.refresh()
        async let third: Void = expired.refresh()
        _ = await (first, second, third)
    }

    private var quickActions: some View {
        let layout = widthClass == .regular
            ? AnyLayout(HStackLayout(spacing: Spacing.m))
            : AnyLayout(VStackLayout(spacing: Spacing.m))
        return layout {
            Button(Messages.text("dashboard.quickAddStock")) { navigator.push(.moveStock(.add)) }
                .buttonStyle(.stoky(fullWidth: true))
            Button(Messages.text("dashboard.quickConsumeStock")) { navigator.push(.moveStock(.consume)) }
                .buttonStyle(.stoky(.outline, fullWidth: true))
            Button(Messages.text("dashboard.quickUploadReceipt")) { navigator.push(.uploadReceipt()) }
                .buttonStyle(.stoky(.outline, fullWidth: true))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(Messages.text("dashboard.quickTitle")))
    }

    private func restockSection(_ shown: HomeRestock) -> some View {
        PageSection(title: Messages.text("dashboard.restockTitle")) {
            if shown.rows.isEmpty {
                empty(Messages.text("dashboard.restockEmpty"))
            } else {
                VStack(spacing: 0) {
                    ForEach(shown.rows) { row in
                        restockRow(row, isLast: row.id == shown.rows.last?.id)
                    }
                }
                if shown.hidden > 0 {
                    link(Messages.text("dashboard.restockMore", ["count": shown.hidden]), to: .inventory(restockOnly: true))
                }
            }
        } aside: {
            link(Messages.text("dashboard.restockListLink"), to: .shopping)
        }
    }

    private func restockRow(_ row: StockOverviewRow, isLast: Bool) -> some View {
        let amount = HomeRestock.amount(row, Messages.text)
        return ItemRow(
            title: row.name, density: .compact, variant: .plain,
            meta: amount.map { [RowMeta(label: Messages.text("dashboard.restockAmountLabel"), value: $0)] } ?? [],
            isLast: isLast
        ) {
            StockStatusBadge(state: Stock.state(total: row.totalStock, isLow: row.isLowStock))
        } onOpen: {
            navigator.push(.product(id: row.id))
        }
    }

    private var expirySection: some View {
        PageSection(title: Messages.text("dashboard.expiryTitle", ["days": HomeExpiry.question.days])) {
            // Without both answers nothing can be said to be safe.
            if let past = expired.value, let near = expiring.value {
                expiryRows(HomeExpiry(expired: past, expiring: near, pending: session.queue.state.pending))
            } else if expiring.value == nil {
                SectionState(phase: expiring.phase) { Task { await expiring.refresh() } }
            } else {
                SectionState(phase: expired.phase) { Task { await expired.refresh() } }
            }
        } aside: {
            link(Messages.text("dashboard.expiryInventoryLink"), to: .inventory())
        }
    }

    @ViewBuilder private func expiryRows(_ shown: HomeExpiry) -> some View {
        if shown.rows.isEmpty {
            empty(Messages.text("dashboard.expiryEmpty"))
        } else {
            VStack(spacing: 0) {
                ForEach(shown.rows) { row in
                    expiryRow(row, isLast: row.id == shown.rows.last?.id)
                }
            }
            if shown.hasMore { note(Messages.text("dashboard.expiryMore")) }
        }
    }

    /// `ExpiryRow` in `src/components/inventory/ExpiryStatus.tsx`.
    private func expiryRow(_ row: HomeExpiry.Row, isLast: Bool) -> some View {
        let batch = row.batch
        return ItemRow(
            title: batch.product.name, density: .compact, variant: .plain,
            meta: [
                RowMeta(label: Messages.text("inventory.expiring.quantityLabel"),
                        value: Quantity.text(batch.quantity, batch.unit, Messages.text)),
                RowMeta(label: Messages.text("inventory.expiring.locationLabel"),
                        value: batch.location?.name ?? Messages.text("inventory.expiring.noLocation")),
            ],
            isLast: isLast
        ) {
            ExpiryStatusBadge(days: row.days)
        } onOpen: {
            navigator.push(.product(id: batch.productId))
        }
    }

    private func link(_ title: String, to route: Route) -> some View {
        Button(title) { navigator.push(route) }.buttonStyle(.stoky(.link))
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
    }
}
