import SwiftUI

/// Colour tokens, by the names `globals.css` gives them.
///
/// Values are the web's light and dark blocks, transcribed once here until
/// `scripts/sync-tokens.ts` (PLAN Phase 2) generates an asset catalogue from
/// the CSS so the two cannot drift. Every pair below has a row in the web's
/// `check-contrast.ts`; a token added here without one there is a token
/// nothing audits.
extension Color {
    static let stokyBackground = Color(light: 0xF4F6F4, dark: 0x0F1714)
    static let stokyCard = Color(light: 0xFFFFFF, dark: 0x16211C)
    static let stokyForeground = Color(light: 0x12201A, dark: 0xE6EEE9)
    static let stokyMutedForeground = Color(light: 0x3D4E46, dark: 0xA3B3AB)
    static let stokyPrimary = Color(light: 0x0E4F42, dark: 0x8DDCC5)
    static let stokyPrimaryForeground = Color(light: 0xFFFFFF, dark: 0x062A22)
    static let stokyDestructive = Color(light: 0x8A1220, dark: 0xF5A8A8)
    static let stokyBorder = Color(light: 0xC9D3CD, dark: 0x2A3A33)

    // States: always paired with a word in the UI, never colour alone.
    static let stokyOk = Color(light: 0xDCEDE4, dark: 0x113D2E)
    static let stokyOkForeground = Color(light: 0x0B4A32, dark: 0x9FE3C8)
    static let stokyWarn = Color(light: 0xFBEBD2, dark: 0x4A3410)
    static let stokyWarnForeground = Color(light: 0x6A4300, dark: 0xF4D28C)
    static let stokyDanger = Color(light: 0xFBE3E3, dark: 0x4A1A1E)
    static let stokyDangerForeground = Color(light: 0x8A1220, dark: 0xF5A8A8)
    static let stokyNeutral = Color(light: 0xEAEEEB, dark: 0x22302A)
    static let stokyNeutralForeground = Color(light: 0x12201A, dark: 0xE6EEE9)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }
}

/// Sizes the primitives guarantee. 48 pt is the web's floor (above HIG's
/// 44); nothing outside `DesignSystem/` restates it.
enum Metrics {
    static let minimumTarget: CGFloat = 48
    static let rowSpacing: CGFloat = 12
    static let cornerRadius: CGFloat = 12
}
