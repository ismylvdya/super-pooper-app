import Foundation
import Testing
@testable import SuperPooperApp

@Suite("Pool line order")
struct PoolLineOrderTests {
    @Test func storedOrderWinsOverTaskPropertiesAndClock() {
        let urgent = makeTask("Urgent") {
            $0.isHighPriority = true
            $0.feel = .needEnergy
            $0.due = TaskDue(TestCalendar.wednesday)
            $0.timeEstimate = 15
        }
        let longer = makeTask("Longer") { $0.timeEstimate = 240 }
        let scenario = DayScenario(tasks: [urgent, longer], manualOrder: [longer.name, urgent.name])
        for time in ["10:00", "18:00"] {
            #expect(scenario.build(at: TestCalendar.context(TestCalendar.wednesday, time)).poolNames == [longer.name, urgent.name])
        }
    }

    @Test func unplacedTasksKeepInputOrder() {
        let names = ["Z", "A", "M"]
        #expect(DayScenario(tasks: names.map { makeTask($0) }).build().poolNames == names)
    }
}
