import Testing
@testable import SuperPooperApp

struct AlarmSnoozeLabelTests {
    @Test func blankUsesTheDefaultAndCustomTextCanInsertTheDuration() {
        #expect(AlarmSnoozeLabel.text(template: "  ", minutes: 15, defaultTitle: "Snooze for 15 min") == "Snooze for 15 min")
        #expect(AlarmSnoozeLabel.text(template: "Again in {minutes} min", minutes: 15, defaultTitle: "") == "Again in 15 min")
        #expect(AlarmSnoozeLabel.text(template: "Later", minutes: 15, defaultTitle: "") == "Later")
    }
}
