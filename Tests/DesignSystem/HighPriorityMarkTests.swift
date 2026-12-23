import SwiftUI
import Testing
@testable import SuperPooperApp

/// A high-priority task's plate is soft red wherever a task stands; there is no icon before its name and no setting
/// to choose another look (D-184). The priority icon (in the review's chip) is the triangle (.25540).
struct HighPriorityMarkTests {
    private let high = makeTask("Call the bank") { $0.isHighPriority = true }
    private let plain = makeTask("Read")

    @Test func aHighPriorityTaskIsFilledInTheHighColor() {
        #expect(TestConfig.tokens.plateTint(for: high) != nil)
        #expect(TestConfig.tokens.opacity(.toggleChipFill) > 0 && TestConfig.tokens.opacity(.toggleChipFill) < 1, "soft, not solid")
    }

    @Test func changingThePriorityTextKeepsTheSameFillInBothThemes() {
        let defaults = TestConfig.tokens
        let custom = defaults.overridingColors(["high": "#18AA50"])
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        #expect(defaults.highPriorityFill.resolvedColor(with: light) == custom.highPriorityFill.resolvedColor(with: light))
        #expect(defaults.highPriorityFill.resolvedColor(with: dark) == custom.highPriorityFill.resolvedColor(with: dark))
        #expect(custom.highPriorityFill.resolvedColor(with: light) != custom.highPriorityFill.resolvedColor(with: dark))
        #expect(defaults.uiColor(.high).resolvedColor(with: dark) != custom.uiColor(.high).resolvedColor(with: dark))
    }

    @Test func aPlainTaskKeepsItsPlate() {
        #expect(TestConfig.tokens.plateTint(for: plain) == nil)
    }

    @Test func thePriorityIconIsTheTriangle() {
        #expect(TestConfig.decode(IconSet.self, "icons.json")[.high] == "exclamationmark.triangle.fill")
    }
}
