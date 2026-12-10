import Foundation

/// Tunable numbers of the day logic (from `rules.json`).
struct DayRules: Codable, Hashable, Sendable {
    /// Which planning levels are promoted to this week when the date falls in the current week.
    var autoPromoteFrom: [TaskStatus.Name]
    /// A link found by an event's title matches an event starting at most this far from the start it names.
    var eventLinkToleranceSeconds: Double
    /// The evening and overnight window for turning the day early, on the phone's clock.
    var earlyDayTurnFrom: LocalTime
    var earlyDayTurnUntil: LocalTime
    var relativeDateUntil: LocalTime

    func earlyDayTurnTarget(in context: DayContext) -> LocalDate? {
        let time = LocalTime(context.now, in: context.calendar)
        let civilDay = LocalDate(context.now, in: context.calendar)
        guard time >= earlyDayTurnFrom || time < min(earlyDayTurnUntil, context.boundary) else { return nil }
        let target = time >= earlyDayTurnFrom ? civilDay.adding(days: 1) : civilDay
        return target == context.today.adding(days: 1) ? target : nil
    }

    /// Display span for timed tasks, habits and reminders. Only calendar events have an end time.
    var timelineEntryMinutes: Int

    var timelineEntrySpan: TimeInterval { TimeInterval(timelineEntryMinutes * 60) }
}
