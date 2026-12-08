import Foundation
import Testing
@testable import SuperPooperApp

/// The pool reflects the same stored line order on each day.
@Suite("Manual pool order")
struct ManualOrderTests {
    private let context = TestCalendar.context(TestCalendar.wednesday, "10:00")
    private let a = makeTask("A") { $0.isHighPriority = true }
    private let b = makeTask("B") { $0.timeEstimate = 2 }
    private let c = makeTask("C") { $0.timeEstimate = 60 }

    @Test func tasksWithoutALineKeepTheirInputOrder() {
        #expect(DayScenario(tasks: [c, b, a]).build(at: context).poolNames == ["C", "B", "A"])
    }

    @Test func knownTasksKeepTheUserOrder() {
        #expect(ordered(["C", "A", "B"], [a, b, c]) == ["C", "A", "B"])
    }

    @Test func propertyEditsDoNotBreakTheManualOrder() {
        let urgentB = b.applying([.highPriority(true), .due(TaskDue("2026-10-21")), .feel(.needEnergy)])
        let slowA = a.applying([.highPriority(false), .timeEstimate(240)])
        #expect(ordered(["C", "A", "B"], [slowA, urgentB, c]) == ["C", "A", "B"])
    }

    @Test func anUnplacedTaskFollowsTheStoredLines() {
        let energy = makeTask("N energy") { $0.feel = .needEnergy }
        #expect(DayScenario(tasks: [a, b, c, energy]).build(at: context).poolNames == ["A", "B", "C", "N energy"])
        #expect(ordered(["C", "B", "A"], [a, b, c, energy]) == ["C", "B", "A", "N energy"])
    }

    @Test func unplacedTasksKeepTheirRelativeOrder() {
        let energy = makeTask("N energy") { $0.feel = .needEnergy }
        let halfHour = makeTask("N half hour") { $0.timeEstimate = 30 }
        #expect(ordered(["C", "B", "A"], [a, b, c, energy, halfHour]) == ["C", "B", "A", "N energy", "N half hour"])
    }

    @Test func aNewTaskWithTheFirstLineGoesToTheTop() {
        let urgent = makeTask("Urgent") { $0.isHighPriority = true; $0.due = TaskDue("2026-10-21") }
        #expect(ordered(["Urgent", "C", "A", "B"], [a, b, c, urgent]) == ["Urgent", "C", "A", "B"])
    }

    @Test func namesThatAreNoLongerInThePoolAreIgnored() {
        #expect(ordered(["Gone", "C", "A", "Archived since", "B"], [a, b, c]) == ["C", "A", "B"])
    }

    @Test func doneTasksLeaveThePoolEvenWhenDraggedUp() {
        let doneC = makeTask("C", status: .done) { $0.completedDate = LocalDate("2026-10-21") }
        #expect(ordered(["C", "A", "B"], [a, b, doneC]) == ["A", "B"])
    }

    @Test func theSameLineOrderSurvivesADayTurn() {
        let scenario = DayScenario(tasks: [a, b, c], manualOrder: ["C", "B", "A"])
        #expect(scenario.build(at: context).poolNames == ["C", "B", "A"])
        #expect(scenario.build(at: context.focused(on: context.dayEnd)).poolNames == ["C", "B", "A"])
    }

    @Test func timelineTasksInTheManualOrderStayOnTheTimeline() {
        let timed = makeTask("Timed") { $0.due = TaskDue("2026-10-21T16:00") }
        let plan = DayScenario(tasks: [a, b, c, timed], manualOrder: ["Timed", "C", "B", "A"]).build(at: context)
        #expect(plan.poolNames == ["C", "B", "A"])
        #expect(plan.timelineTaskNames == ["Timed"])
    }

    private func ordered(_ manual: [String], _ tasks: [TaskItem]) -> [String] {
        DayScenario(tasks: tasks, manualOrder: manual).build(at: context).poolNames
    }
}
