import Foundation

extension TaskItem {
    /// An inherited deadline belongs to the parent. A habit's old date can also carry its reminder or rule start.
    func clearingOwnDue() -> [TaskEdit] {
        guard let date = ownDue else { return [] }
        guard isHabit else { return [.due(nil)] }
        var changes: [TaskEdit] = [.due(nil)]
        if reminderTimes.isEmpty, let time = date.time { changes.append(.reminderTimes([time])) }
        if let rule = recurrence, rule.startDate == nil { changes.append(.recurrence(rule.starting(date.day))) }
        return changes
    }

    /// The in-memory result of applying changes (the file is the source of truth; this mirrors it).
    func applying(_ changes: [TaskEdit]) -> TaskItem {
        var task = self
        for change in changes {
            switch change {
            case .status(let value):
                task.status = value
                if value != .done { task.completedDate = nil }
            case .complete(let day):
                task.status = .done
                task.completedDate = day
            case .reopen:
                task.status = .thisWeek
                task.completedDate = nil
            case .highPriority(let value): task.isHighPriority = value
            case .stepsOneByOne(let value): task.stepsOneByOne = value
            case .showsAsProject(let value): task.showsAsProject = value
            case .started(let value): task.isStarted = value
            case .inTodayPool(let value): task.isInTodayPool = value
            case .notTomorrow(let value): task.isNotTomorrow = value
            case .overdue(let value): task.isOverdue = value
            case .poolSection(let value): task.poolSection = value
            case .due(let value):
                task.due = value
                task.inheritsDueDate = nil
                task.isOverdue = false
                // A task's alarm is of its time: with the time it goes.
                if value?.time == nil, !task.isHabit { task.alarms = [] }
            case .addProject(let name):
                if !task.projects.contains(where: { $0.isSameNoteName(as: name) }) { task.projects.append(name) }
            case .parent(let name): task.projects = name.map { [$0] } ?? []
            case .subtaskOrder(let value): task.subtaskOrder = value
            case .feel(let value): task.feel = value
            case .timeZone(let value): task.timeZone = value
            case .mark(let mark, let day): task.marks[day] = mark
            case .recurrence(let rule):
                task.recurrence = rule
                task.hasUnreadableRecurrence = false
            case .reminderTimes(let times): task.reminderTimes = times.sorted()
            case .alarms(let value): task.alarms = value
            case .habitColor(let value): task.habit.color = value
            case .harmful(let value): task.habit.harmful = value
            case .repeatable(let value): task.habit.repeatable = value
            case .showInToday(let value): task.habit.showInToday = value
            case .timeOfDay(let value): task.habit.timeOfDay = value
            case .twiceADay(let value): task.habit.twiceADay = value
            case .twiceCountsDouble(let value): task.habit.twiceCountsDouble = value
            case .habitQuantityTracking(let value): task.habit.quantity = value
            case .habitQuantity(let value, let day):
                var amounts = task.quantities ?? [:]
                amounts[day] = value
                task.quantities = amounts.isEmpty ? nil : amounts
            case .weeklyGoal(let value): task.habit.weeklyGoal = value
            case .allowedSkips(let value): task.habit.allowedSkips = value
            }
        }
        return task
    }
}
