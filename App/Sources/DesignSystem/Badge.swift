import SwiftUI
import StokyCore

/// The only pill (`src/components/ui/badge.tsx`). `ok`/`warn`/`danger` are
/// reserved for state and mean healthy, needs attention, wrong; anything that
/// is not a state takes `neutral`. `outline` is for a badge on a row already
/// tinted with its own tone.
struct Badge: View {
    enum Variant { case solid, outline }

    let text: String
    var tone: Tone = .neutral
    var variant: Variant = .solid
    var glyph: Glyph?
    /// A spinner before the words, for a receipt being read.
    var isBusy = false
    var density: Density = .default

    var body: some View {
        HStack(spacing: Spacing.s) {
            if isBusy { ProgressView().controlSize(.mini).tint(tone.ink).accessibilityHidden(true) }
            if let glyph { GlyphImage(glyph, size: 16) }
            Text(text)
        }
        .font(density.badge)
        .foregroundStyle(tone.ink)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(variant == .solid ? tone.fill : Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
        .overlay {
            if variant == .outline {
                RoundedRectangle(cornerRadius: Metrics.badgeRadius)
                    .strokeBorder(tone == .neutral ? Color.stokyInput : tone.ink, lineWidth: 1)
            }
        }
    }
}

/// The one place stock state becomes words (`StockStatus.tsx`). A healthy row
/// is never tinted, so `ok` has nothing to clash with and stays solid.
struct StockStatusBadge: View {
    let state: Stock.State
    var onTintedRow = false
    var density: Density = .default

    var body: some View {
        Badge(text: words, tone: state.tone, variant: onTintedRow && state != .ok ? .outline : .solid, density: density)
    }

    private var words: String {
        switch state {
        case .ok: Messages.text("inventory.stockOk")
        case .low: Messages.text("inventory.lowStock")
        case .empty: Messages.text("inventory.noStock")
        }
    }
}

/// How much is left, in the colour of its state (`StockAmount`). The amount
/// arrives formatted with its unit. In a row, `RowMeta` takes the tone.
struct StockAmount: View {
    let amount: String
    let state: Stock.State

    var body: some View {
        Text(amount).fontWeight(.medium).foregroundStyle(state.tone.ink)
    }
}

/// When it goes off, in words (`ExpiryStatus.tsx`). `days` are whole calendar
/// days: 0 today, negative once past.
struct ExpiryStatusBadge: View {
    let days: Int
    var onTintedRow = false
    var density: Density = .default

    var body: some View {
        Badge(text: words, tone: tone, variant: onTintedRow ? .outline : .solid, density: density)
    }

    private var words: String {
        days < 0
            ? Messages.text("inventory.expiryStatus.past", ["days": -days])
            : Messages.text("inventory.expiryStatus.upcoming", ["days": days])
    }

    // shortcut: `EXPIRING_SOON_DAYS` (`lib/inventory/batches.ts`) lives here, move it when StokyCore has the expiry rules
    private var tone: Tone {
        if days < 0 { return .danger }
        return days <= 3 ? .warn : .neutral
    }
}
