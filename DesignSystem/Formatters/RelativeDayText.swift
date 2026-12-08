import Foundation

enum RelativeDayText {
    static func includesDate(in context: DayContext) -> Bool {
        LocalTime(context.now, in: context.calendar) < BundledConfig.rules.day.relativeDateUntil
    }

    static func format(_ key: String, day: LocalDate, context: DayContext) -> String {
        let name = L10n.string(key)
        guard includesDate(in: context) else { return name }
        let date = DateText.format(day, .dateTime.month(.abbreviated).day(), calendar: context.calendar)
        return L10n.format("due.relativeWithDate", name, date)
    }
}
