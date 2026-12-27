import SwiftUI
import StokyCore

/// Sizes, spacing and radii, by what they are for. Colours are generated
/// (`ColorTokens.swift`); nothing outside `DesignSystem/` restates either.
nonisolated enum Metrics {
    /// The web's floor for anything a thumb presses, above Apple's 44. Always
    /// a minimum, never a fixed height: text grows.
    static let minimumTarget: CGFloat = 48
    static let largeTarget: CGFloat = 56
    static let touchRow: CGFloat = 64

    static let badgeRadius: CGFloat = 4
    static let controlRadius: CGFloat = 6
    static let cardRadius: CGFloat = 8
    /// The kitchen's cards.
    static let touchCardRadius: CGFloat = 12
    static let primaryActionRadius: CGFloat = 16
}

/// The steps of the web's 4 px scale its screens use.
nonisolated enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// The web's type scale as text styles, so Dynamic Type works. The comment is
/// the web's size; a screen never asks for a size of its own.
nonisolated extension Font {
    /// 24 bold.
    static let stokyPageTitle = Font.title2.bold()
    /// 20 bold.
    static let stokyDialogTitle = Font.title3.bold()
    /// 18 semibold.
    static let stokySectionTitle = Font.headline
    /// 16.
    static let stokyBody = Font.body
    /// 16 medium.
    static let stokyBodyMedium = Font.body.weight(.medium)
    /// 14: row details, hints, controls.
    static let stokySmall = Font.subheadline
    /// 14 medium: buttons, badges, labels.
    static let stokySmallMedium = Font.subheadline.weight(.medium)
}

/// How far away it is read from (`DECISIONS.md` SCREENS there).
nonisolated enum Density {
    /// Inicio and the expiry blocks.
    case compact
    case `default`
    /// The kitchen and the list being shopped: larger, and rows of 64.
    case touch

    var pageTitle: Font { self == .touch ? .largeTitle.bold() : .stokyPageTitle }
    var rowTitle: Font { self == .touch ? .title3.weight(.medium) : .stokyBodyMedium }
    var badge: Font { self == .touch ? .title3.weight(.medium) : .stokySmallMedium }
    var rowDetail: Font { self == .touch ? .stokyBody : .stokySmall }
    var emptyTitle: Font { self == .touch ? .title2.weight(.semibold) : .stokySectionTitle }
    var emptyBody: Font { self == .touch ? .title3 : .stokyBody }
}

/// The pair a state wears. Never the only carrier: the word is always there.
extension Tone {
    var fill: Color {
        switch self {
        case .neutral: .stokyMuted
        case .ok: .stokyOk
        case .warn: .stokyWarn
        case .danger: .stokyDanger
        }
    }

    var ink: Color {
        switch self {
        case .neutral: .stokyMutedForeground
        case .ok: .stokyOkForeground
        case .warn: .stokyWarnForeground
        case .danger: .stokyDangerForeground
        }
    }
}
