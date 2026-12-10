import Foundation
import Testing
@testable import SuperPooperApp

@Suite("Overdue repeats")
struct OverdueRepeatsTests {
    private let context = TestCalendar.context(TestCalendar.wednesday, "09:25")

    private func notification(at time: String, kind: PlannedNotification.Kind = .habit) -> PlannedNotification {
        PlannedNotification(id: "habit|Vitamins|2026-10-21|09:00", kind: kind, title: "Vitamins",
                            fireDate: TestCalendar.date(TestCalendar.wednesday, time), taskName: "Vitamins",
                            day: LocalDate(TestCalendar.wednesday), key: "habit|Vitamins|09:00")
    }

    @Test func anOverdueSlotUsesTheConfiguredIntervalAndOriginalIdentifier() throws {
        let original = notification(at: "09:00")
        let normalSlot = original.identified(as: original.key)
        let plan = OverdueRepeats.plan([original, normalSlot], minutes: 15, context: context)
        #expect(plan.count == 1)
        let repeating = try #require(plan.first)
        #expect(repeating.original == normalSlot)
        #expect(repeating.interval == 900)
    }

    @Test func onlyOpenSlotsWithAnotherDeliveryBeforeDayEndRepeat() {
        #expect(OverdueRepeats.plan([notification(at: "10:00")], minutes: 10, context: context).isEmpty)
        #expect(OverdueRepeats.plan([notification(at: "08:00", kind: .event)], minutes: 10, context: context).isEmpty)
        let evening = TestCalendar.context(TestCalendar.wednesday, "23:59")
        #expect(OverdueRepeats.plan([notification(at: "08:00")], minutes: 1200, context: evening).isEmpty)
    }

    @Test func theLegacyRoundIsReadBackFromTheIdentifier() {
        #expect(NotificationIdentifier.round("sp|again|task|Call @ Anna|2026-10-21|4@1729500000") == 4)
        #expect(NotificationIdentifier.round("sp|habit|Vitamins|09:00") == 0)
    }
}
