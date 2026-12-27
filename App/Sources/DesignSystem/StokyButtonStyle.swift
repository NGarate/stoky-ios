import SwiftUI

/// The web's `Button` (`src/components/ui/button.tsx`), as a style:
/// `Button(…) { … }.buttonStyle(.stoky(.outline))`.
struct StokyButtonStyle: ButtonStyle {
    enum Variant {
        /// The web's `default`: at most one on a screen.
        case primary
        /// The button that confirms a destruction. What opens it is `destructiveGhost`.
        case destructive
        case outline
        case secondary
        case ghost
        case destructiveGhost
        /// Underlined, and starts where the text around it starts.
        case link
    }

    enum Size {
        case regular
        /// Narrower, not shorter: 48 is the floor.
        case small
        case large
        /// `large` with the kitchen's type.
        case touch
        /// Square, for a glyph alone; give the button an `accessibilityLabel`.
        case icon
    }

    let variant: Variant
    let size: Size
    let fullWidth: Bool

    func makeBody(configuration: Configuration) -> some View {
        StokyButtonBody(configuration: configuration, style: self)
    }
}

extension ButtonStyle where Self == StokyButtonStyle {
    static func stoky(
        _ variant: StokyButtonStyle.Variant = .primary,
        size: StokyButtonStyle.Size = .regular,
        fullWidth: Bool = false
    ) -> StokyButtonStyle {
        StokyButtonStyle(variant: variant, size: size, fullWidth: fullWidth)
    }
}

private struct StokyButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: StokyButtonStyle
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(style.size == .touch ? .title3.weight(.medium) : .stokySmallMedium)
            .underline(style.variant == .link)
            .multilineTextAlignment(style.variant == .link ? .leading : .center)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, style.size == .icon ? 0 : Spacing.s)
            .frame(minWidth: Metrics.minimumTarget, minHeight: minHeight, alignment: style.variant == .link ? .leading : .center)
            .frame(maxWidth: style.fullWidth ? CGFloat.infinity : nil)
            .foregroundStyle(ink)
            .background(fill, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
            .overlay {
                if style.variant == .outline {
                    RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.stokyInput, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.5)
    }

    private var horizontalPadding: CGFloat {
        if style.variant == .link || style.size == .icon { return 0 }
        switch style.size {
        case .small: return 12
        case .large, .touch: return 32
        case .regular, .icon: return 16
        }
    }

    private var minHeight: CGFloat {
        style.size == .large || style.size == .touch ? Metrics.largeTarget : Metrics.minimumTarget
    }

    private var ink: Color {
        switch style.variant {
        case .primary: .stokyPrimaryForeground
        case .destructive: .stokyDestructiveForeground
        case .outline, .secondary, .ghost: .stokyForeground
        case .destructiveGhost: .stokyDestructive
        case .link: .stokyPrimary
        }
    }

    /// Pressed is what the web shows on hover.
    private var fill: Color {
        let pressed = configuration.isPressed
        switch style.variant {
        case .primary: return Color.stokyPrimary.opacity(pressed ? 0.9 : 1)
        case .destructive: return Color.stokyDestructive.opacity(pressed ? 0.9 : 1)
        case .outline: return pressed ? .stokyAccent : .stokyBackground
        case .secondary: return Color.stokySecondary.opacity(pressed ? 0.8 : 1)
        case .ghost, .destructiveGhost: return pressed ? .stokyAccent : .clear
        case .link: return .clear
        }
    }
}
