import SwiftUI

/// How the Today / Tomorrow chips show: each knows its icon and its day's name.
extension QuickDue {
    var icon: Icon {
        switch self {
        case .today: .today
        case .tomorrow: .tomorrow
        }
    }

    /// The day's name, as a due date says it.
    func title(in context: DayContext) -> String {
        switch self {
        case .today: RelativeDayText.format("due.today", day: context.today, context: context)
        case .tomorrow: RelativeDayText.format("due.tomorrow", day: context.today.adding(days: 1), context: context)
        }
    }

    /// The chip's identifier on the task page (UI tests find it by this).
    var chipIdentifier: String {
        switch self {
        case .today: "taskPage.chip.today"
        case .tomorrow: "taskPage.chip.tomorrow"
        }
    }
}
