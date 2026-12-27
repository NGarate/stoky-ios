import StokyAPI
import StokyCore
import SwiftUI

/// Cocina (`src/app/(dashboard)/kitchen/page.tsx`): what to eat before it goes
/// off, read from a metre away on a tablet that nobody touches for days.
struct KitchenScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expiring = Loader(Procedures.Inventory.getExpiringItems, HomeExpiry.question)
    @State private var stock = Loader(Procedures.Inventory.getStockOverview, HomeKitchen.lowStock)
    @State private var lists = Loader(Procedures.Shopping.list, ShoppingListQuery())
    @State private var adding = HomeKitchenList()

    private var pending: [QueuedOperation] { session.queue.state.pending }

    var body: some View {
        PageScaffold(title: Messages.text("kitchen.title"), width: .screen, onRefresh: { await refresh() }) {
            SyncBanner()
            PageHeader(title: Messages.text("kitchen.title"), density: .touch)
            if let batches = expiring.value {
                let kitchen = HomeKitchen(batches)
                KitchenSection(title: Messages.text("kitchen.useNow")) { useNow(kitchen.urgent) }
                columns {
                    KitchenSection(title: Messages.text("kitchen.thisWeek")) { thisWeek(kitchen.later) }
                    KitchenSection(title: Messages.text("kitchen.runningOut")) { runningOut }
                }
                if let at = expiring.fetchedAt {
                    Text(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                        .font(Density.touch.rowDetail)
                        .foregroundStyle(Color.stokyMutedForeground)
                }
            } else {
                PageState(phase: expiring.phase) { Task { await expiring.refresh() } }
            }
        }
        .task(id: expiring.trigger(reads)) { await expiring.load(from: reads) }
        .task(id: stock.trigger(reads)) { await stock.load(from: reads) }
        .task(id: lists.trigger(reads)) { await lists.load(from: reads) }
        .task {
            // Nobody touches it, and it must not show yesterday.
            while (try? await Task.sleep(for: .seconds(5 * 60))) != nil { await refresh() }
        }
    }

    /// Together: without a server each one takes its time to give up.
    private func refresh() async {
        async let first: Void = expiring.refresh()
        async let second: Void = stock.refresh()
        async let third: Void = lists.refresh()
        _ = await (first, second, third)
    }

    // MARK: Usar ya

    @ViewBuilder private func useNow(_ batches: [DatedBatch]) -> some View {
        if batches.isEmpty {
            nothingUrgent
        } else {
            LazyVGrid(columns: cards, alignment: .leading, spacing: Spacing.l) {
                ForEach(batches) { card($0) }
            }
        }
    }

    private var cards: [GridItem] {
        let size: GridItem.Size = typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 280)
        return [GridItem(size, spacing: Spacing.l, alignment: .top)]
    }

    private func card(_ batch: DatedBatch) -> some View {
        let left = Projection.left(of: batch, pending: pending)
        let one = Quantity.unit(batch.unit, count: 1, Messages.text)
        return UseNowCard(
            name: batch.product.name,
            days: batch.daysUntilExpiry ?? 0,
            location: batch.location?.name ?? Messages.text("kitchen.noLocation"),
            left: HomeKitchen.left(left, batch.unit, Messages.text),
            buttonTitle: Messages.text("kitchen.useOneUnit", ["unit": one]),
            buttonLabel: Messages.text("kitchen.useOneOf", ["unit": one, "name": batch.product.name]),
            useDisabled: left < 1
        ) {
            session.useOne(batch)
        }
    }

    private var nothingUrgent: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("kitchen.nothingUrgent")).font(Density.touch.emptyTitle)
            Text(Messages.text("kitchen.nothingUrgentHint")).font(Density.touch.emptyBody)
        }
        .foregroundStyle(Color.stokyOkForeground)
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyOk, in: RoundedRectangle(cornerRadius: Metrics.touchCardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.touchCardRadius).strokeBorder(Color.stokyOkForeground, lineWidth: 1)
        }
    }

    // MARK: What only has to be read

    /// Side by side on a tablet, one under the other on a phone.
    private func columns<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = widthClass == .regular && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.xl))
            : AnyLayout(VStackLayout(spacing: Spacing.xl))
        return layout { content() }.padding(.top, Spacing.l)
    }

    @ViewBuilder private func thisWeek(_ batches: [DatedBatch]) -> some View {
        if batches.isEmpty {
            EmptyState(title: Messages.text("kitchen.nothingThisWeek"), density: .touch)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(batches) { batch in
                    ItemRow(title: batch.product.name, density: .touch, variant: .plain, isLast: batch.id == batches.last?.id) {
                        ExpiryStatusBadge(days: batch.daysUntilExpiry ?? 0, density: .touch)
                    }
                }
            }
        }
    }

    // MARK: Se está acabando

    /// "Nothing is missing" is only said when the server has said it.
    @ViewBuilder private var runningOut: some View {
        if let overview = stock.value {
            let rows = Projection.stock(overview.products, pending: pending)
            if rows.isEmpty {
                EmptyState(title: Messages.text("kitchen.nothingRunningOut"), density: .touch)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        shortRow(row, isLast: row.id == rows.last?.id)
                    }
                }
            }
        } else if stock.phase == .loading {
            Text(Messages.text("kitchen.runningOutLoading"))
                .font(Density.touch.emptyBody)
                .foregroundStyle(Color.stokyMutedForeground)
        } else {
            Text(Messages.text("kitchen.runningOutFailed"))
                .font(Density.touch.emptyBody)
                .foregroundStyle(Color.stokyDangerForeground)
            Button(Messages.text("kitchen.runningOutRetry")) { Task { await stock.refresh() } }
                .buttonStyle(.stoky(.outline))
        }
    }

    private func shortRow(_ row: StockOverviewRow, isLast: Bool) -> some View {
        ItemRow(
            title: row.name, density: .touch, variant: .plain,
            meta: [RowMeta(label: Messages.text("kitchen.leftLabel"), value: HomeKitchen.stock(row, Messages.text))],
            isLast: isLast
        ) {
            StockStatusBadge(state: Stock.state(total: row.totalStock, isLow: true), density: .touch)
        } actions: {
            if let onList = HomeKitchen.onList(row, Messages.text) {
                Text(onList).font(Density.touch.emptyBody).foregroundStyle(Color.stokyMutedForeground)
            } else {
                Button(Messages.text("kitchen.addToList")) {
                    adding.add(row, to: lists, creating: Messages.text("kitchen.listName"), in: session)
                }
                .buttonStyle(.stoky(.outline, size: .touch))
                .accessibilityLabel(Text(Messages.text("kitchen.addToListOf", ["name": row.name])))
            }
        }
    }
}

/// `PageSection` has no touch density yet: the same, with the kitchen's heading.
private struct KitchenSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(title)
                .font(Density.touch.emptyTitle)
                .foregroundStyle(Color.stokyHeading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading(.h2)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
