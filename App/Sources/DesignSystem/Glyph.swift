import SwiftUI

/// Every Lucide icon the web draws, by Lucide's name, as the SF Symbol that
/// stands for it. Two have no counterpart and are bundled as Lucide drew them.
/// `ArrowLeft` and `Loader2` are absent: the system draws the way back, and a
/// spinner is `ProgressView`.
nonisolated enum Glyph: String, CaseIterable {
    case alertCircle = "exclamationmark.circle"
    case alertTriangle = "exclamationmark.triangle"
    case camera
    case check = "checkmark"
    case checkCircle = "checkmark.circle"
    case chevronDown = "chevron.down"
    case circleUser = "person.crop.circle"
    case cookingPot = "lucide-cooking-pot"
    case crop
    case house
    case minus
    case package = "shippingbox"
    case pencil
    case plus
    case receipt = "lucide-receipt"
    case scanLine = "barcode.viewfinder"
    case scanText = "text.viewfinder"
    case search = "magnifyingglass"
    case send = "paperplane"
    case settings = "gearshape"
    case shoppingCart = "cart"
    case trash
    case upload = "tray.and.arrow.up"
    case x = "xmark"
    case zoomIn = "plus.magnifyingglass"
    case zoomOut = "minus.magnifyingglass"

    var isBundled: Bool { self == .cookingPot || self == .receipt }

    /// For the places that take an `Image` (a tab). In content, `GlyphImage`.
    var image: Image {
        isBundled ? Image(rawValue) : Image(systemName: rawValue)
    }
}

/// An icon at the web's 16, 20 or 24, growing with the text. Hidden from
/// VoiceOver: the words beside it, or the control's label, carry the meaning.
struct GlyphImage: View {
    private let glyph: Glyph
    @ScaledMetric private var side: CGFloat

    init(_ glyph: Glyph, size: CGFloat = 20) {
        self.glyph = glyph
        _side = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Group {
            if glyph.isBundled {
                glyph.image.resizable().scaledToFit()
            } else {
                // A symbol overshoots its point size; this lands it in Lucide's box.
                glyph.image.font(.system(size: side * 0.85))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

extension Label where Title == Text, Icon == GlyphImage {
    /// `Label("Escanear", glyph: .scanLine)`: an icon and its words in a button.
    init(_ title: String, glyph: Glyph) {
        self.init {
            Text(title)
        } icon: {
            GlyphImage(glyph)
        }
    }
}
