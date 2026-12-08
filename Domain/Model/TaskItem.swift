import Foundation

/// A task or habit as the app understands it, whatever format its store keeps it in. Its text is not part of the
/// model; the store reads it on demand.
struct TaskItem: Identifiable, Hashable, Codable, Sendable {
    /// Where the store keeps it; nothing outside the store looks inside.
    var id: TaskID
    /// The title, and the name other items refer to it by (TaskNotes: the file name without `.md`).
    var name: String
    var status: TaskStatus
    var isHighPriority: Bool = false
    /// A project done step by step: of its open subtasks only the first is up to do, the others wait for it (`TaskSteps`).
    var stepsOneByOne = false
    /// Shown on the Lists page under Projects (`ProjectList`): a parent that holds tasks, not a task to do itself — it
    /// does not come into the pool and is not checked off.
    var showsAsProject = false
    var due: TaskDue?
    var inheritsDueDate: Bool?
    var ownDue: TaskDue? { inheritsDueDate == true ? nil : due }
    var timeEstimate: Int?
    /// Names of the items this one is a subtask of.
    var projects: [String] = []
    /// Its place among the parent's subtasks, once they were put in order; nil = after those, by name.
    var subtaskOrder: Int?
    var feel: TaskFeel = .neutral
    var recurrence: RecurrenceRule?
    /// The item repeats by a rule the app cannot read (a problem on it): it never comes up in a day, yet it is a habit.
    var hasUnreadableRecurrence = false
    /// A recurring task's mark of each day it was marked on.
    var marks: [LocalDate: HabitMark] = [:]
    /// Quantity-mode entries by logical day, separate from completion marks.
    var quantities: [LocalDate: HabitQuantityEntry]?
    /// Habit reminders, several per day (`reminder_times`, `HH:mm`).
    var reminderTimes: [LocalTime] = []
    /// The times that ring as alarms.
    var alarms: [TimeAlarm] = []
    /// The zone the due time and reminder times are kept in (IANA name); nil = wall-clock times (`ZonedTimes`).
    var timeZone: String?
    var habit = HabitOptions()
    var completedDate: LocalDate?
    var dateCreated: Date?
    /// `date_created` on the clock it was written by (no zone): where a habit's days and history start.
    var created: TaskDue?
    var dateModified: Date?
    var problems: [TaskProblem] = []
    /// Its day passed with it not done, and it was carried into today's pool without a time (`docs/BACKEND.md`).
    var isOverdue = false
    /// Begun: the `/` of its checkbox. The task stays in its list.
    var isStarted = false
    /// In today's pool (`🏊 in_today_pool`): the day's turn puts it there by `TodayPool`'s rule, Not today takes it out.
    /// A habit never has it: it comes up by its rule.
    var isInTodayPool = false
    /// Kept out of tomorrow's pool, planned in the morning review the day before (`🏊 not_tomorrow_pool`).
    var isNotTomorrow = false
    /// The pool's section it stands in (`🏊 section_…`, `PoolSectionTag`); nil = by its routine, or the section of the rest.
    var poolSection: String?
    /// What repeats: the day (and time) its open line stands on in the file, the nearest day it is to be done. Nil = no line.
    var nextLine: TaskDue?
    /// Its place among the store's lines; a list keeps that order. Nil = by name, after those.
    var storeOrder: Int?

    /// A habit has the habit status or repeats by a rule (even one that cannot be read).
    var isHabit: Bool { status == .habit || recurrence != nil || hasUnreadableRecurrence }
    var isArchived: Bool { status == .archived }
    /// Where an archived note goes back to: a task to Soon, a habit among the habits.
    var statusOutOfArchive: TaskStatus { isHabit ? .habit : .thisWeek }
    /// A task of a later planning level (or done, or archived) can be brought to this week.
    var canPromote: Bool { !isHabit && !status.isThisWeek }
    /// Habits that are not archived, and only those switched on for Today, take part in the day.
    var isInTodayHabits: Bool { isHabit && !isArchived && habit.showInToday }
    /// Times of day a habit is planned at: its reminders, or the time of an older-style `due`.
    var habitTimes: [LocalTime] {
        // Carried over from a day it missed: today it has no times of its own.
        if isOverdue { return [] }
        if !reminderTimes.isEmpty { return reminderTimes }
        return due?.time.map { [$0] } ?? []
    }
    func mark(on day: LocalDate) -> HabitMark? { marks[day] }
    func quantityEntry(on day: LocalDate) -> HabitQuantityEntry? {
        guard let entry = quantities?[day], entry.mark != nil else { return nil }
        return entry
    }

    func dayMark(on day: LocalDate) -> HabitMark? {
        guard habit.quantityTracking != nil else { return mark(on: day) }
        return quantityEntry(on: day)?.mark
    }
    /// Done as of `day`: a task done at all, a habit (a repeatable subtask too) marked so that day is closed.
    func isDone(on day: LocalDate) -> Bool {
        isHabit ? isHabitDayFinished(mark: dayMark(on: day)) : status.isCompleted
    }

    func isHabitDayFinished(mark: HabitMark?) -> Bool {
        if habit.quantityTracking != nil { return mark == .done }
        return HabitMarking.isDayClosed(mark, twiceADay: isTwiceADay)
    }

    /// A habit done twice a day: the Twice option, or two or more reminders a day (the second Done is Twice).
    var isTwiceADay: Bool { habit.quantityTracking == nil && (habit.twiceADay || reminderTimes.count >= 2) }
}

/// A data issue found in a single note (shown as a badge, never as a push).
enum TaskProblem: Hashable, Codable, Sendable {
    case unknownRecurrence(String)
    /// A repeat with no start in the note (no DTSTART, `due` or `date_created`): its days are counted from a fixed day.
    case recurrenceWithoutStart
    /// A value the store could not read (as written there).
    case invalidValue(field: TaskField, value: String)
}
