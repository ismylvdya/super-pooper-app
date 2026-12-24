import Testing
import UIKit
@testable import SuperPooperApp

/// Glyphs cut to their ink (`TemplateGlyph`).
@MainActor
struct CapHeightIconTests {
    private let scale: CGFloat = 3

    @Test func aNameThatIsNoSymbolHasNoImage() {
        #expect(TemplateGlyph.symbol("no.such.symbol.at.all", extent: 10, along: .vertical, scale: scale) == nil)
    }

    @Test func contextMenuFitsHabitAssetsAndSymbolsToTheSameExtent() throws {
        let extent: CGFloat = 18
        let icons = TestConfig.decode(IconSet.self, "icons.json")
        for name in [icons[.habitMarkDone], "forward.end", "number", "trash"] {
            let icon = try #require(TemplateGlyph.menuImage(name, extent: extent, scale: scale))
            let ink = InkBounds.of(icon, scale: scale)
            #expect(abs(max(ink.width, ink.height) - extent) <= 1 / scale)
        }
    }

    @Test func theStartedCircleUsesASeparateSizeInMenus() throws {
        let extent: CGFloat = 20
        let icons = TestConfig.decode(IconSet.self, "icons.json")
        let sizeScale = try #require(TestConfig.tokens.menuIconScale(for: .partial))
        #expect(TestConfig.tokens.menuIconScale(for: .start) == sizeScale)
        #expect(TestConfig.tokens.menuIconScale(for: .done) == nil)

        let glyph = try #require(TemplateGlyph.asset(icons[.started]))
        let originalInk = InkBounds.of(glyph, scale: scale)
        #expect(abs(originalInk.height - glyph.size.height) <= 1 / scale)

        let icon = try #require(TemplateGlyph.menuImage(icons[.started], extent: extent * sizeScale, scale: scale,
                                                       preservesAssetBounds: true))
        let ink = InkBounds.of(icon, scale: scale)
        #expect(abs(ink.height - extent * sizeScale) <= 1 / scale)
    }
}
