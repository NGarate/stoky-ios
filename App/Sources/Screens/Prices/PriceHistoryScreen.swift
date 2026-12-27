import StokyAPI
import StokyCore
import SwiftUI

/// What one product has cost and where it is cheapest
/// (`src/app/(dashboard)/prices/[productId]/page.tsx`).
struct PriceHistoryScreen: View {
    @Environment(ReadCache.self) private var reads
    @State private var history: Loader<PriceHistoryInput, [PriceRecord]>
    @State private var latest: Loader<ProductIDInput, [PriceRecord]>
    @State private var asTable = false

    init(productId: String) {
        _history = State(initialValue: Loader(Procedures.Price.getHistory, PriceHistoryInput(productId: productId, days: 90),
                                              keepsPrevious: true))
        _latest = State(initialValue: Loader(Procedures.Price.getLatestPrices, ProductIDInput(productId: productId)))
    }

    var body: some View {
        PageScaffold(title: Messages.text("prices.history"), onRefresh: { await refresh() }) {
            SyncBanner()
            PageHeader(title: Messages.text("prices.history"))
            // Over every state: a range that failed is still there to be changed.
            Field(label: Messages.text("common.date")) {
                MenuPicker(choices: ranges, selection: $history.input.days)
            }
            if let records = history.value {
                evolution(PricesChart(records)).priceCard()
                comparison.priceCard()
            } else {
                PageState(phase: history.phase) { Task { await refresh() } }
            }
        }
        .task(id: history.trigger(reads)) { await history.load(from: reads) }
        .task(id: latest.trigger(reads)) { await latest.load(from: reads) }
    }

    private func refresh() async {
        async let first: Void = history.refresh()
        async let second: Void = latest.refresh()
        _ = await (first, second)
    }

    private var ranges: [Choice<Int>] {
        [
            Choice(30, "30 \(Messages.text("common.days"))"),
            Choice(90, "90 \(Messages.text("common.days"))"),
            Choice(180, "6 \(Messages.text("common.months"))"),
            Choice(365, "1 \(Messages.text("common.year"))"),
        ]
    }

    // MARK: Evolución

    private func evolution(_ chart: PricesChart) -> some View {
        PageSection(title: Messages.text("prices.chart.title")) {
            if chart.days.isEmpty {
                none
            } else if asTable {
                PriceTable(chart: chart)
            } else {
                PriceLines(chart: chart)
            }
        } aside: {
            if !chart.days.isEmpty {
                Button(Messages.text(asTable ? "prices.chart.chartView" : "prices.chart.tableView")) { asTable.toggle() }
                    .buttonStyle(.stoky(.outline, size: .small))
            }
        }
    }

    private var none: some View {
        Text(Messages.text("prices.noPrices")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
    }

    // MARK: Comparación

    private var comparison: some View {
        PageSection(title: Messages.text("prices.comparison")) {
            if let records = latest.value {
                let compared = PricesComparison(records)
                if compared.shops.isEmpty {
                    none
                } else {
                    Text(compared.summary(Messages.text)).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
                    ForEach(compared.shops) { shop in
                        ShopPrice(shop: shop, dearest: compared.dearest)
                    }
                }
            } else {
                SectionState(phase: latest.phase) { Task { await latest.refresh() } }
            }
        }
    }
}

/// One shop: its price, a bar for comparing it, and how it was paid.
private struct ShopPrice: View {
    let shop: PricesComparison.Shop
    let dearest: Double

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.l) {
                    name
                    Spacer(minLength: 0)
                    price
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    name
                    price
                }
            }
            bar
            FlowLayout {
                if shop.isBest { Badge(text: Messages.text("prices.bestPrice")) }
                Text(PricesComparison.detail(shop, Messages.text))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(shop.record.store.name)
            .font(shop.isBest ? .stokySectionTitle : .stokyBody)
            .foregroundStyle(Color.stokyForeground)
    }

    private var price: some View {
        Text(Prices.perUnit(shop.record, Messages.text) ?? "")
            .font(shop.isBest ? .stokySectionTitle : .stokyBodyMedium)
            .foregroundStyle(shop.isBest ? Color.stokyHeading : Color.stokyForeground)
    }

    /// `GaugeBar` in the chart's colours. From zero, so that two prices nearly
    /// the same look it.
    private var bar: some View {
        GeometryReader { track in
            Capsule()
                .fill(shop.isBest ? Color.stokyChartEmphasis : Color.stokyChartMuted)
                .frame(width: track.size.width * GaugeBar.fraction(shop.unitPrice, of: dearest))
        }
        .frame(height: 8)
        .background(Color.stokyMuted, in: Capsule())
        .accessibilityHidden(true)
    }
}

/// The chart's numbers for whoever cannot see it, with every shop.
private struct PriceTable: View {
    let chart: PricesChart

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: Spacing.xl, verticalSpacing: Spacing.s) {
                GridRow {
                    Text(Messages.text("prices.chart.xAxis")).gridColumnAlignment(.leading)
                    ForEach(chart.stores, id: \.self) { Text($0) }
                }
                .font(.stokySmallMedium)
                .foregroundStyle(Color.stokyMutedForeground)
                ForEach(chart.days) { day in
                    Color.stokyBorder.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(Dates.day(day.date, .short))
                        ForEach(chart.stores, id: \.self) { store in
                            cell(day.prices[store], at: store)
                        }
                    }
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyForeground)
                }
            }
        }
    }

    @ViewBuilder private func cell(_ price: Double?, at store: String) -> some View {
        if let price {
            let money = Money.unitPrice(price, chart.currency)
            Text(money).monospacedDigit().accessibilityLabel(Text("\(store), \(money)"))
        } else {
            Text("—").accessibilityHidden(true)
        }
    }
}

private extension View {
    /// The web's box around each half of this screen.
    func priceCard() -> some View {
        padding(Spacing.l)
            .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
            }
    }
}
