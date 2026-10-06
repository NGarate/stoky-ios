import SwiftUI
import StokyCore

/// The only pill. `ok`/`warn`/`danger` are reserved for state and mean
/// healthy, needs attention, wrong; anything that is not a state takes
/// `neutral`. `outline` is for a badge sitting on a row already tinted with
/// its own tone (`src/components/ui/badge.tsx`).
struct Badge: View {
    enum Variant { case solid, outline }

    let text: String
    var tone: Tone = .neutral
    var variant: Variant = .solid

    var body: some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(foreground)
            .background(
                Capsule().fill(variant == .solid ? background : .clear)
            )
            .overlay(
                Capsule().strokeBorder(foreground.opacity(variant == .outline ? 0.6 : 0), lineWidth: 1)
            )
            .accessibilityLabel(text)
    }

    private var background: Color {
        switch tone {
        case .neutral: .stokyNeutral
        case .ok: .stokyOk
        case .warn: .stokyWarn
        case .danger: .stokyDanger
        }
    }

    private var foreground: Color {
        switch tone {
        case .neutral: .stokyNeutralForeground
        case .ok: .stokyOkForeground
        case .warn: .stokyWarnForeground
        case .danger: .stokyDangerForeground
        }
    }
}

/// Stock state has one answer (`StokyCore.Stock.state`); this badge wears it.
/// Four screens each deriving it is how one product came to wear two
/// different words on the web (ISSUES UI-11).
struct StockStatusBadge: View {
    let total: Double
    let isLow: Bool
    var onTintedRow = false

    var body: some View {
        let state = Stock.state(total: total, isLow: isLow)
        Badge(text: label(for: state), tone: state.tone, variant: onTintedRow && state != .ok ? .outline : .solid)
    }

    private func label(for state: Stock.State) -> String {
        switch state {
        case .ok: Messages.text("inventory.stockOk")
        case .low: Messages.text("inventory.lowStock")
        case .empty: Messages.text("inventory.noStock")
        }
    }
}
