import Foundation

extension TaskEntry {
    /// The task as the app knows it. `section`: where the line stands, which with its checkbox gives the status.
    /// `follows`: the parent's day, for a subtask with no date of its own.
    func item(in section: TaskSection, parentName: String?, order: Int?, follows: LocalDate? = nil,
              format: TaskFileFormat) -> TaskItem {
        var item = TaskItem(id: TaskID(id ?? ""), name: name, status: status(in: section))
        item.isHighPriority = isHigh
        item.hasDescription = note.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        item.stepsOneByOne = stepsOneByOne
        item.showsAsProject = showsAsProject
        item.due = date.map { TaskDue(day: $0, time: time) } ?? follows.map { TaskDue(day: $0) }
        item.inheritsDueDate = date == nil && follows != nil ? true : nil
        item.alarms = alarm.map { [TimeAlarm(sound: $0 == format.alarmDefaultSound ? nil : $0)] } ?? []
        item.projects = parentName.map { [$0] } ?? []
        item.subtaskOrder = order
        item.feel = feel
        item.timeZone = zone
        item.completedDate = completed
        item.isOverdue = isOverdue
        item.isStarted = box == .started
        item.isInTodayPool = inTodayPool
        item.isNotTomorrow = notTomorrow
        item.poolSection = poolSection
        return item
    }

    /// The line with its parent's date and time when it has none of its own: where a subtask without a date stands.
    func following(_ parent: TaskEntry?) -> TaskEntry {
        guard date == nil, let parent else { return self }
        var line = self
        line.date = parent.date
        line.time = parent.time
        return line
    }

    private func status(in section: TaskSection) -> TaskStatus {
        if box == .done || section == .done { return .done }
        switch section {
        case .soon: return .thisWeek
        case .halfYear: return .halfYear
        case .someday: return .someday
        case .archive: return .archived
        case .done, .trash: return .done
        }
    }

    /// Takes on the fields of `item`; the line's text and subtasks stay. The section follows from `TaskSection.of`.
    mutating func update(from item: TaskItem, format: TaskFileFormat) {
        name = item.name
        box = item.status == .done ? .done : item.isStarted ? .started : .open
        isHigh = item.isHighPriority
        stepsOneByOne = item.stepsOneByOne
        showsAsProject = item.showsAsProject
        date = item.due?.day
        time = item.due?.time
        alarm = item.alarms.first.map { $0.sound ?? format.alarmDefaultSound }
        feel = item.feel
        zone = item.timeZone
        completed = item.completedDate
        isOverdue = item.isOverdue
        inTodayPool = item.isInTodayPool
        notTomorrow = item.isNotTomorrow
        poolSection = item.poolSection
    }
}

extension TaskSection {
    /// Where a task of that status stands: a section is a planning level, whatever the date (a deadline).
    static func of(_ item: TaskItem, current: TaskSection) -> TaskSection {
        switch item.status {
        case .thisWeek: return .soon
        case .halfYear: return .halfYear
        case .someday: return .someday
        case .archived: return .archive
        // A done task stays where it is until it is put away, and then it is in Done already.
        case .done: return current
        case .habit: return .soon
        }
    }
}
