import Charts
import StokyCore
import SwiftUI

/// The stock over time, one step a movement
/// (`src/components/inventory/StockHistoryChart.tsx`). To VoiceOver it is one
/// sentence: the rows under it carry every number.
struct StockChart: View {
    let lines: [StockLedger.Line]
    let summary: String

    var body: some View {
        Chart(lines) { line in
            LineMark(x: date(line), y: total(line))
                // Each total holds from its movement until the next one.
                .interpolationMethod(.stepStart)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(Color.stokyGauge)
            PointMark(x: date(line), y: total(line))
                .symbolSize(28)
                .foregroundStyle(Color.stokyGauge)
        }
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.stokyBorder)
                AxisValueLabel(collisionResolution: .greedy(minimumSpacing: Spacing.s)).foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(Color.stokyBorder)
                AxisValueLabel().foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .frame(height: 288)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(summary))
    }

    private func date(_ line: StockLedger.Line) -> PlottableValue<Date> {
        .value(Messages.text("products.history.dateHeader"), line.entry.createdAt)
    }

    private func total(_ line: StockLedger.Line) -> PlottableValue<Double> {
        .value(Messages.text("products.history.totalHeader"), line.total)
    }
}
