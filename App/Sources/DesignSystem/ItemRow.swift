import SwiftUI
import StokyCore

/// Every list of things uses this row. Its grammar is fixed: a **title**
/// that links to the thing, a **status** badge opposite it, the details as
/// a two-column **meta** list, and **actions** last
/// (`src/components/ui/item-row.tsx`).
///
/// Two rules the component enforces and callers must not work around:
/// the title links and the row does not (a row that is entirely a link
/// announces its whole contents as its accessible name and leaves nowhere
/// to put an action), and `tone` is never the only carrier: a tinted row
/// always has the badge that says the same thing in words.
struct ItemRow<Status: View, Actions: View>: View {
    enum Density {
        /// Dense desktop lists.
        case compact
        /// Inventory, products, prices, receipts, settings.
        case `default`
        /// `/kitchen` and `/shopping`: a trolley in one hand, read from a metre.
        case touch

        var titleFont: Font {
            switch self {
            case .compact: .body
            case .default: .body.weight(.medium)
            case .touch: .title3.weight(.semibold)
            }
        }

        var verticalPadding: CGFloat {
            switch self {
            case .compact: 6
            case .default: 10
            case .touch: 16
            }
        }
    }

    struct Meta: Identifiable {
        let id = UUID()
        let label: String
        let value: String
    }

    let title: String
    var density: Density = .default
    var tone: Tone? = nil
    var meta: [Meta] = []
    var destination: (() -> Void)? = nil
    @ViewBuilder var status: () -> Status
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                titleView
                Spacer(minLength: 8)
                status()
            }
            if !meta.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                    ForEach(meta) { item in
                        GridRow {
                            Text(item.label).foregroundStyle(Color.stokyMutedForeground)
                            Text(item.value)
                        }
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) { actions() }
        }
        .padding(.vertical, density.verticalPadding)
        .frame(minHeight: Metrics.minimumTarget)
        .listRowBackground(tone.map(backgroundColor))
    }

    @ViewBuilder private var titleView: some View {
        if let destination {
            Button(action: destination) {
                Text(title).font(density.titleFont).foregroundStyle(Color.stokyForeground)
            }
            .buttonStyle(.plain)
            .frame(minHeight: Metrics.minimumTarget, alignment: .leading)
        } else {
            Text(title).font(density.titleFont)
        }
    }

    private func backgroundColor(_ tone: Tone) -> Color {
        switch tone {
        case .neutral: .stokyNeutral
        case .ok: .stokyOk
        case .warn: .stokyWarn
        case .danger: .stokyDanger
        }
    }
}

extension ItemRow where Actions == EmptyView {
    init(title: String, density: Density = .default, tone: Tone? = nil, meta: [Meta] = [],
         destination: (() -> Void)? = nil, @ViewBuilder status: @escaping () -> Status) {
        self.init(title: title, density: density, tone: tone, meta: meta, destination: destination,
                  status: status, actions: { EmptyView() })
    }
}
