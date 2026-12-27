import Charts
import StokyCore
import SwiftUI

/// The lines of `src/components/price/PriceChart.tsx`, a colour for each shop.
/// Alone in its file: Swift Charts is all that needs a Mac to be checked.
struct PriceLines: View {
    let chart: PricesChart
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let colours: [Color] = [.stokySeries1, .stokySeries2, .stokySeries3, .stokySeries4]
    /// What VoiceOver calls the axes and the lines.
    private static let words = (
        date: Messages.text("prices.chart.xAxis"),
        price: Messages.text("prices.title"),
        store: Messages.text("prices.chart.legend"))
    private static let hairline = StrokeStyle(lineWidth: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            lines
            // One line is named by the title.
            if chart.series.count > 1 { legend }
            if chart.stores.count > chart.series.count {
                Text(Messages.text("prices.chart.otherStores", ["count": chart.stores.count - chart.series.count]))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
        }
    }

    private var lines: some View {
        Chart(chart.points) { point in
            LineMark(x: .value(Self.words.date, point.date, unit: .day), y: .value(Self.words.price, point.price))
                .foregroundStyle(by: .value(Self.words.store, point.store))
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.monotone)
                .accessibilityHidden(true)
            // A shop seen once has no line: its dot is all there is of it.
            PointMark(x: .value(Self.words.date, point.date, unit: .day), y: .value(Self.words.price, point.price))
                .foregroundStyle(by: .value(Self.words.store, point.store))
                .symbolSize(80)
                .accessibilityLabel(Text("\(point.store), \(Dates.day(point.date, .short))"))
                .accessibilityValue(Text(Money.unitPrice(point.price, chart.currency)))
        }
        .chartForegroundStyleScale(domain: chart.series, range: Array(Self.colours.prefix(chart.series.count)))
        .chartLegend(.hidden)
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: Self.hairline).foregroundStyle(Color.stokyBorder)
                AxisValueLabel(format: .dateTime.day().month(.abbreviated),
                               collisionResolution: .greedy(minimumSpacing: Spacing.s))
                    .foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine(stroke: Self.hairline).foregroundStyle(Color.stokyBorder)
                AxisValueLabel {
                    if let price = value.as(Double.self) {
                        Text(Money.unitPrice(price, chart.currency)).foregroundStyle(Color.stokyMutedForeground)
                    }
                }
            }
        }
        .frame(height: 320)
        // The topmost price is centred on its line, so half of it is above the chart.
        .padding(.top, typeSize.isAccessibilitySize ? Spacing.xl : 0)
    }

    /// The colour is a swatch and the name is ink: the colours tell lines
    /// apart and are too faint to be read.
    private var legend: some View {
        FlowLayout(spacing: Spacing.l) {
            ForEach(Array(chart.series.enumerated()), id: \.element) { index, store in
                HStack(spacing: Spacing.s) {
                    Circle().fill(Self.colours[index]).frame(width: 12, height: 12).accessibilityHidden(true)
                    Text(store).font(.stokySmall).foregroundStyle(Color.stokyForeground)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(Messages.text("prices.chart.legend")))
    }
}
