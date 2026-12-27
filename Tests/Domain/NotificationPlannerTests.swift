import Foundation
import Testing
@testable import SuperPooperApp

/// Which local notifications should be pending (`<notifications>`), with the real horizon and limit
/// from `rules.json`. Wednesday 2026-10-21; the horizon is Wednesday … Tuesday 2026-10-27.
@Suite("Notification planning")
struct NotificationPlannerTests {
    private let planner = NotificationPlanner(horizonDays: TestConfig.rules.notifications.horizonDays,
                                              limit: TestConfig.rules.notifications.limit)
    private let vitamins = makeHabit("Vitamins 💊", time: "09:00")

    @Test func theConfigPlansAWeekAheadWithinTheIOSLimit() {
        #expect(TestConfig.rules.notifications.horizonDays == 7)
        #expect(TestConfig.rules.notifications.limit <= 64)
    }

    @Test func aTimedHabitGetsOneNotificationPerDayOfTheHorizon() {
        let planned = plan([vitamins], at: "08:00")
        // The next one carries the slot identifier (it replaces an older delivered one), the rest are per day.
        #expect(planned.map(\.id) == ["habit|Vitamins 💊|09:00"] + days(22...27).map { "habit|Vitamins 💊|\($0)|09:00" })
        #expect(planned.map { clockTime($0.fireDate) } == Array(repeating: "09:00", count: 7))
        #expect(planned.map(\.day.isoString) == days(21...27))
        #expect(planned.allSatisfy { $0.kind == .habit && $0.taskName == "Vitamins 💊" && $0.title == "Vitamins 💊" })
    }

    @Test func aTimeThatHasPassedIsNeverPlanned() {
        #expect(plan([vitamins], at: "09:00").map(\.day.isoString) == days(22...27))
        #expect(plan([vitamins], at: "13:25").map(\.day.isoString) == days(22...27))
    }

    @Test func completedDaysAreSkippedAndPartialDaysArePlanned() {
        let marked = vitamins.applying([.mark(.done, on: LocalDate("2026-10-21")),
                                        .mark(.partial, on: LocalDate("2026-10-23"))])
        #expect(plan([marked], at: "08:00").map(\.day.isoString) == days(22...27))
    }

    @Test func theNextReminderOfTheDayStillComesAfterTheFirstDone() {
        let twoReminders = makeHabit("Stretch", status: .habit) { $0.reminderTimes = [LocalTime("09:00"), LocalTime("09:01")] }
        let doneOnce = twoReminders.applying([.mark(.done, on: LocalDate("2026-10-21"))])
        let today = plan([doneOnce], at: "09:00").filter { $0.day.isoString == "2026-10-21" }
        #expect(today.map { clockTime($0.fireDate) } == ["09:01"])

        let doneTwice = twoReminders.applying([.mark(.twice, on: LocalDate("2026-10-21"))])
        #expect(plan([doneTwice], at: "09:00").allSatisfy { $0.day.isoString != "2026-10-21" })
    }

    @Test func skipTodayRemovesOnlyTodaysNotification() {
        #expect(plan([vitamins], at: "08:00", skipped: ["Vitamins 💊"]).map(\.day.isoString) == days(22...27))
    }

    @Test func onlyDaysOfTheRuleArePlanned() {
        let laundry = makeHabit("Laundry", rule: "DTSTART:20260905;FREQ=WEEKLY;BYDAY=SA", time: "10:00")
        #expect(plan([laundry], at: "08:00").map(\.day.isoString) == ["2026-10-24"])
    }

    @Test func untimedHabitsAndTasksAreNotPlanned() {
        let water = makeHabit("Water")
        let errand = makeTask("Errand") { $0.due = TaskDue("2026-10-21") }
        let undated = makeTask("Undated")
        #expect(plan([water, errand, undated], at: "08:00").isEmpty)
    }

    @Test func aTaskWithATimeInTheFutureIsPlannedOnce() throws {
        let parcel = makeTask("Pick up parcel") { $0.due = TaskDue("2026-10-21T16:00") }
        let friday = makeTask("Friday call") { $0.due = TaskDue("2026-10-23T10:00") }
        let planned = plan([friday, parcel], at: "13:25")
        #expect(planned.map(\.id) == ["task|Pick up parcel", "task|Friday call"])
        let first = try #require(planned.first)
        #expect(first.kind == .task && first.day == LocalDate("2026-10-21") && clockTime(first.fireDate) == "16:00")
    }

    /// "Not today" takes a timed task out of today, its notification too; on its next date it notifies again.
    @Test func aTaskMovedOutOfTodayDoesNotNotifyToday() {
        let parcel = makeTask("Pick up parcel") { $0.due = TaskDue("2026-10-21T16:00") }
        let friday = makeTask("Friday call") { $0.due = TaskDue("2026-10-23T10:00") }
        #expect(plan([parcel, friday], at: "13:25", skipped: ["Pick up parcel", "Friday call"]).map(\.id) == ["task|Friday call"])
    }

    /// A timed task of any open list notifies: a date in Soon or Someday stays there (a deadline); an archived one does not.
    @Test func timedTasksOfEveryOpenListArePlanned() {
        let backlog = makeTask("Backlog", status: .halfYear) { $0.due = TaskDue("2026-10-23T10:00") }
        let waiting = makeTask("Waiting", status: .someday) { $0.due = TaskDue("2026-10-22T10:00") }
        let archived = makeTask("Old", status: .archived) { $0.due = TaskDue("2026-10-22T11:00") }
        #expect(Set(plan([backlog, waiting, archived], at: "08:00").map(\.id)) == ["task|Backlog", "task|Waiting"])
    }

    @Test func pastAndCompletedTasksAreNotPlanned() {
        let past = makeTask("At noon") { $0.due = TaskDue("2026-10-21T12:00") }
        let done = makeTask("Done", status: .done) { $0.due = TaskDue("2026-10-21T18:00") }
        let archived = makeTask("Archived", status: .archived) { $0.due = TaskDue("2026-10-22T18:00") }
        #expect(plan([past, done, archived], at: "13:25").isEmpty)
    }

    @Test func remindersArePlannedUnlessCompletedOrPast() {
        let reminders = [makeReminder("Later", at: "15:00"), makeReminder("Done", at: "16:00", completed: true),
                         makeReminder("Earlier", at: "11:00")]
        let planned = planner.plan(tasks: [], reminders: reminders, skipped: [], context: TestCalendar.context())
        #expect(planned.map(\.title) == ["Later"])
        #expect(planned.first?.kind == .reminder && planned.first?.taskName == nil)
    }

    @Test func theLimitKeepsTheNearestOnesFirst() {
        let limited = NotificationPlanner(horizonDays: 7, limit: 3)
        let evening = makeHabit("Evening", time: "21:00")
        let parcel = makeTask("Parcel") { $0.due = TaskDue("2026-10-21T16:00") }
        let planned = limited.plan(tasks: [evening, vitamins, parcel], reminders: [makeReminder("Laundry out", at: "15:00")],
                                   skipped: [], context: TestCalendar.context(TestCalendar.wednesday, "13:25"))
        #expect(planned.map(\.title) == ["Laundry out", "Parcel", "Evening"])
        #expect(planned.map(\.fireDate) == planned.map(\.fireDate).sorted())
    }

    @Test func stillValidTodayKeepsTodaysEvenAfterTheirTime() {
        let parcel = makeTask("Parcel") { $0.due = TaskDue("2026-10-21T12:00") }
        let friday = makeTask("Friday") { $0.due = TaskDue("2026-10-23T12:00") }
        let water = makeHabit("Water at ten", time: "10:00")
        let context = TestCalendar.context(TestCalendar.wednesday, "13:25")
        let valid = planner.stillValidToday(tasks: [vitamins, parcel, friday, water], reminders: [], skipped: ["Water at ten"], context: context)
        // Today's vitamins (per day and as the delivered slot of an open day) and the parcel.
        let todays = valid.filter { $0.day == LocalDate("2026-10-21") }
        #expect(Set(todays.map(\.id)) == ["habit|Vitamins 💊|2026-10-21|09:00", "habit|Vitamins 💊|09:00", "task|Parcel"])

        let marked = vitamins.applying([.mark(.done, on: LocalDate("2026-10-21"))])
        let doneParcel = parcel.applying([.complete(on: LocalDate("2026-10-21"))])
        let afterMarking = planner.stillValidToday(tasks: [marked, doneParcel], reminders: [], skipped: [], context: context)
        #expect(!afterMarking.contains { $0.day == LocalDate("2026-10-21") })
    }

    /// A habit's notification under its slot identifier is the same notification: it keeps the habit's color for its
    /// picture. The slot copies used to be built field by field, and one of the two copies left the color out.
    @Test func aSlotIdentifiedNotificationKeepsTheHabitsColor() {
        let colored = makeHabit("Vitamins 💊", time: "09:00") { $0.habit.color = "#FF2D55" }
        let upcoming = plan([colored], at: "08:00")
        #expect(upcoming.first?.id == "habit|Vitamins 💊|09:00")
        #expect(upcoming.allSatisfy { $0.colorHex == "#FF2D55" })
        let valid = planner.stillValidToday(tasks: [colored], reminders: [], skipped: [], context: TestCalendar.context(TestCalendar.wednesday, "13:25"))
        #expect(valid.contains { $0.id == "habit|Vitamins 💊|09:00" })
        #expect(valid.allSatisfy { $0.colorHex == "#FF2D55" })
    }

    /// A notification lives its logical day (D-040): yesterday's open habit notification is not kept today, as the
    /// widgets and the restore of a swiped one already decide (`StaleNotifications`).
    @Test func yesterdaysHabitNotificationIsNotKeptToday() {
        let context = TestCalendar.context(TestCalendar.wednesday, "08:00")
        let valid = planner.stillValidToday(tasks: [vitamins], reminders: [], skipped: [], context: context)
        #expect(!valid.contains { $0.day < context.today })
        #expect(valid.allSatisfy { !StaleNotifications.isOver($0.day, today: context.today) })
        #expect(valid.contains { $0.id == "habit|Vitamins 💊|09:00" && $0.day == context.today })
    }

    /// An event alert knows its event and occurrence, for its Delete event button.
    @Test func anEventAlertCarriesItsEventForDeleting() throws {
        var call = makeEvent("Call", from: "18:00", to: "18:30", id: "EK-call")
        call.alarmDates = [TestCalendar.date(TestCalendar.wednesday, "17:50")]
        call.isRecurring = true
        let planned = planner.plan(tasks: [], reminders: [], events: [call], skipped: [], context: TestCalendar.context())
        let alert = try #require(planned.first { $0.kind == .event })
        #expect(alert.eventID == "EK-call" && alert.start == call.start && alert.isRecurringEvent)
        #expect(alert.snoozed(until: call.start).isRecurringEvent)
        #expect(TestConfig.actions.menus[.eventNotification].actions == [.deleteEvent, .snooze, .dismissAlert])
    }

    /// After midnight, before the day boundary, it is still Wednesday: a delivered 01:30 reminder or event alert
    /// of that night stays in Notification Center.
    @Test func aNightReminderOrEventBelongsToTheEveningBefore() {
        let context = TestCalendar.context("2026-10-22", "02:00")
        let reminder = makeReminder("Take pills", day: "2026-10-22", at: "01:30")
        var late = makeEvent("Late show", day: "2026-10-22", from: "01:30", to: "02:30")
        late.alarmDates = [TestCalendar.date("2026-10-22", "01:30")]
        let valid = planner.stillValidToday(tasks: [], reminders: [reminder], events: [late], skipped: [], context: context)
        #expect(Set(valid.map(\.kind)) == [.reminder, .event])
        #expect(valid.allSatisfy { $0.day == LocalDate("2026-10-21") })
    }

    /// The week after the clocks went forward (29 March) has an hour less: counted in calendar days, not in 24-hour
    /// steps, today's delivered habit notification is still valid and stays in Notification Center.
    @Test func todaysHabitNotificationStaysValidAfterTheClocksChange() {
        let habit = makeHabit("Vitamins", rule: "DTSTART:20260101;FREQ=DAILY", time: "09:00")
        let valid = planner.stillValidToday(tasks: [habit], reminders: [], skipped: [], context: TestCalendar.context("2026-03-30", "13:25"))
        #expect(valid.contains { $0.id == NotificationPlanner.habitSlot("Vitamins", LocalTime("09:00")) && $0.day == LocalDate("2026-03-30") })
    }

    // MARK: - Helpers

    private func plan(_ tasks: [TaskItem], at time: String, skipped: Set<String> = []) -> [PlannedNotification] {
        planner.plan(tasks: tasks, reminders: [], skipped: skipped, context: TestCalendar.context(TestCalendar.wednesday, time))
    }

    private func days(_ range: ClosedRange<Int>) -> [String] { range.map { String(format: "2026-10-%02d", $0) } }
}
