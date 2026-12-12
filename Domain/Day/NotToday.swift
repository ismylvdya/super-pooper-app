import Foundation

/// A task set aside on its deadline is overdue immediately, as it would be at the day boundary.
enum NotToday {
    static func isAvailable(for item: DayItem) -> Bool {
        !item.isHabit && !item.isDone
    }

    static func changes(for task: TaskItem, context: DayContext) -> [TaskEdit] {
        guard let due = task.ownDue, context.logicalDay(of: due) == context.today else { return [.inTodayPool(false)] }
        let deadline: [TaskEdit] = due.time == nil ? [] : [.due(TaskDue(day: context.today)), .timeZone(nil)]
        return deadline + [.overdue(true), .inTodayPool(false)]
    }
}
