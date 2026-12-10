import Foundation

enum DueText {
    /// Counted in logical days: 01:00 after midnight is still tonight, shown as a time of today.
    static func format(_ due: TaskDue, context: DayContext) -> String {
        let calendar = context.calendar
        let distance = context.today.days(until: context.logicalDay(of: due))
        let dayText: String
        switch distance {
        case 0: dayText = RelativeDayText.format("due.today", day: context.today, context: context)
        case 1: dayText = RelativeDayText.format("due.tomorrow", day: context.today.adding(days: 1), context: context)
        case -1: dayText = RelativeDayText.format("due.yesterday", day: context.today.adding(days: -1), context: context)
        case 2...6: dayText = due.day.weekday.name(.short, in: calendar)
        default: dayText = DateText.format(due.day, .dateTime.month(.abbreviated).day(), calendar: calendar)
        }
        guard let time = due.time else { return dayText }
        return distance == 0 && !RelativeDayText.includesDate(in: context) ? time.string : L10n.format("due.dayAndTime", dayText, time.string)
    }
}
