import Testing
@testable import SuperPooperApp

/// A field written here that was changed elsewhere too is reported by its domain name; list deltas merge silently.
@Suite("Task conflicts")
struct TaskConflictsTests {
    @Test func clearingAHabitDateKeepsItsReminderAndRecurrenceAnchor() {
        let habit = makeHabit("Water", rule: "FREQ=DAILY", time: "09:00", status: .habit) {
            $0.alarms = [TimeAlarm(time: LocalTime("09:00"))]
        }
        let cleared = habit.applying(habit.clearingOwnDue())
        #expect(cleared.ownDue == nil)
        #expect(cleared.reminderTimes == [LocalTime("09:00")])
        #expect(cleared.alarms == habit.alarms)
        #expect(cleared.recurrence?.startDate == habit.due?.day)
    }

    @Test func clearingAnOwnDateLeavesParentDatesAndRemovesTaskAlarms() {
        let task = makeTask("Call") { $0.due = TaskDue("2026-10-21T10:00"); $0.alarms = [TimeAlarm()] }
        let updated = task.applying(task.clearingOwnDue())
        #expect(updated.ownDue == nil && updated.alarms.isEmpty)
        var child = task
        child.inheritsDueDate = true
        #expect(child.clearingOwnDue().isEmpty)
    }

    @Test func onlySingleValueFieldsChangedOnBothSidesClash() {
        let seen = makeTask("Report")
        var latest = seen
        latest.due = TaskDue("2026-10-23")
        latest.projects = ["Draft"]
        let edits: [TaskEdit] = [.due(TaskDue("2026-10-24")), .addProject("Outline"), .reopen, .highPriority(true)]
        #expect(TaskConflicts.fields(edits, seen: seen, latest: latest) == [.due])
    }


    @Test func completingAndReopeningClashWithAStatusChangedElsewhere() {
        let seen = makeTask("Report")
        var latest = seen
        latest.status = .someday
        #expect(TaskConflicts.fields([.complete(on: LocalDate("2026-10-21"))], seen: seen, latest: latest) == [.status])
    }
}
