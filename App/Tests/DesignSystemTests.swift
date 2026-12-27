import SwiftUI
import Testing
import UIKit
@testable import Stoky

struct DesignSystemTests {
    private func hex(_ name: String, _ style: UIUserInterfaceStyle) throws -> String {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let named = try #require(UIColor(named: "Colors/\(name)", in: .main, compatibleWith: traits), "\(name) is not in the bundle")
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        let converted = named.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #expect(converted)
        return [red, green, blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }

    @Test(arguments: ColorTokens.names)
    func colourIsBundledInBothThemes(name: String) throws {
        _ = try hex(name, .light)
        _ = try hex(name, .dark)
    }

    @Test func coloursAreTheWebs() throws {
        #expect(try hex("background", .light) == "f4f6f4")
        #expect(try hex("background", .dark) == "0d1411")
        #expect(try hex("primary", .light) == "0e4f42")
        #expect(try hex("primary", .dark) == "8ddcc5")
        #expect(try hex("warn", .dark) == "33260c")
    }

    /// A name that does not exist draws nothing, and no compiler says so.
    @Test(arguments: Glyph.allCases)
    func glyphExists(glyph: Glyph) {
        #expect((glyph.isBundled ? UIImage(named: glyph.rawValue) : UIImage(systemName: glyph.rawValue)) != nil)
    }

    @Test func rowsBreakWhereTheyStopFitting() {
        #expect(FlowLayout.breaks(widths: [40, 40, 40], limit: 100, spacing: 8) == [0..<2, 2..<3])
        #expect(FlowLayout.breaks(widths: [46, 46], limit: 100, spacing: 8) == [0..<2])
        #expect(FlowLayout.breaks(widths: [46, 47], limit: 100, spacing: 8) == [0..<1, 1..<2])
        #expect(FlowLayout.breaks(widths: [100, 20], limit: 100, spacing: 8) == [0..<1, 1..<2])
        #expect(FlowLayout.breaks(widths: [], limit: 100, spacing: 8).isEmpty)
    }

    @Test func gaugeStaysInsideItsTrack() {
        #expect(GaugeBar.fraction(1, of: 2) == 0.5)
        #expect(GaugeBar.fraction(3, of: 2) == 1)
        #expect(GaugeBar.fraction(-1, of: 2) == 0)
        #expect(GaugeBar.fraction(1, of: 0) == 0)
    }

    @Test func suggestionsIgnoreAccentsAndCase() {
        let brands = ["Café Ñandú", "Hacendado", "hacendado", " ", "Lácteos"]
        #expect(Suggestions.matching(brands, typed: " NANDU") == ["Café Ñandú"])
        #expect(Suggestions.matching(brands, typed: "lacteos") == ["Lácteos"])
        #expect(Suggestions.matching(brands, typed: "") == ["Café Ñandú", "Hacendado", "Lácteos"])
        #expect(Suggestions.matching(brands, typed: "Lidl").isEmpty)
        #expect(Suggestions.matching((0..<60).map { "Marca \($0)" }, typed: "marca").count == 50)
    }

    @Test func initialsAreTheFirstTwoWords() {
        #expect(Avatar.initials(name: " noel garate ruiz", email: "") == "NG")
        #expect(Avatar.initials(name: "  ", email: "casa@example.org") == "C")
    }
}
