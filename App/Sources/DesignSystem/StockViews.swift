import SwiftUI

/// The 8 pt bar: stock over its minimum, or how much of a list is bought.
/// Decoration: the sentence beside it says the same, so VoiceOver skips it.
struct GaugeBar: View {
    let value: Double
    let total: Double

    var body: some View {
        GeometryReader { bar in
            Capsule()
                .fill(Color.stokyGauge)
                .frame(width: bar.size.width * Self.fraction(value, of: total))
        }
        .frame(height: 8)
        .background(Color.stokyGaugeTrack, in: Capsule())
        .accessibilityHidden(true)
    }

    nonisolated static func fraction(_ value: Double, of total: Double) -> Double {
        total > 0 ? min(1, max(0, value / total)) : 0
    }
}

/// One thing to buy (`ShopRow` in `src/app/(dashboard)/shopping/page.tsx`).
/// The whole row is the target.
struct TickRow: View {
    let name: String
    /// The stock in words, or `shopping.notSentYet`.
    let detail: String
    let isTicked: Bool
    /// The bar is drawn when both are known.
    var stock: Double?
    var minStock: Double?
    /// An addition not sent yet, which cannot be ticked.
    var isWaiting = false
    /// The last of its list has no line under it.
    var isLast = false
    /// Nil for a role that may only look: the same words, and no circle.
    let onToggle: (() -> Void)?

    var body: some View {
        Group {
            if let onToggle {
                Button(action: onToggle) {
                    HStack(spacing: Spacing.m) {
                        circle
                        words
                    }
                    .modifier(TickRowFrame())
                }
                .buttonStyle(TickRowStyle())
                .disabled(isWaiting)
                .accessibilityLabel(Text("\(name), \(detail)"))
                .accessibilityHint(Text(Messages.text(isTicked ? "shopping.untick" : "shopping.tickOff", ["name": name])))
                .accessibilityAddTraits(isTicked ? .isSelected : [])
            } else {
                words
                    .modifier(TickRowFrame())
                    .accessibilityElement(children: .combine)
            }
        }
        .overlay(alignment: .bottom) {
            if !isLast { Color.stokyBorder.frame(height: 1) }
        }
    }

    private var circle: some View {
        GlyphImage(.check, size: 16)
            .foregroundStyle(isTicked ? Color.stokyPrimaryForeground : Color.clear)
            .padding(Spacing.xs)
            .background(isTicked ? Color.stokyPrimary : Color.clear, in: Circle())
            .overlay { Circle().strokeBorder(isTicked ? Color.stokyPrimary : Color.stokyInput, lineWidth: 2) }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.stokyBodyMedium)
                .strikethrough(isTicked)
                .foregroundStyle(isTicked ? Color.stokyMutedForeground : Color.stokyForeground)
            Text(detail)
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
            if let stock, let minStock {
                GaugeBar(value: stock, total: minStock).padding(.top, Spacing.s)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TickRowFrame: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: Metrics.touchRow, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// `.plain` would dim a row that is waiting, and its words are what say why.
private struct TickRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.stokyAccent : Color.clear)
    }
}

/// A batch to use before it goes off: the kitchen's "Usar ya"
/// (`src/app/(dashboard)/kitchen/page.tsx`), read from a metre away.
struct UseNowCard: View {
    let name: String
    /// Whole calendar days, as `ExpiryStatusBadge` takes them.
    let days: Int
    /// The location's name, or `kitchen.noLocation`.
    let location: String
    /// `kitchen.batchLeft`, with what is queued already taken off.
    let left: String
    /// `kitchen.useOneUnit` on the button, `kitchen.useOneOf` for VoiceOver.
    let buttonTitle: String
    let buttonLabel: String
    /// True with less than one left.
    var useDisabled = false
    let onUse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(name).font(.title2.bold())
            ExpiryStatusBadge(days: days, onTintedRow: true, density: .touch)
            Text(location).font(.title3)
            Text(left).font(.title3)
            Button(buttonTitle, action: onUse)
                .buttonStyle(.stoky(size: .touch, fullWidth: true))
                .disabled(useDisabled)
                .accessibilityLabel(Text(buttonLabel))
                .padding(.top, Spacing.s)
        }
        .foregroundStyle(Color.stokyWarnForeground)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyWarn, in: RoundedRectangle(cornerRadius: Metrics.touchCardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.touchCardRadius).strokeBorder(Color.stokyWarnForeground, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}
