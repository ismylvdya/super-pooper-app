import Foundation
import Testing
@testable import SuperPooperApp

/// Which actions a menu offers for an item, and which is its current mark.
struct ActionAvailabilityTests {
    private let full = ActionAvailability(capabilities: StoreCapabilities(opensExternally: true, hasTrash: true))
    private let poolMenu: [ActionID] = [.done, .unmark, .notToday, .delete]
    private let habitMenu: [ActionID] = [.unmark, .done, .skipToday]
    private let habitDayMenu: [ActionID] = [.unmark, .partial, .done, .twice]

    private func item(_ task: TaskItem, _ state: DayItemState = .open) -> DayItem {
        DayItem(task: task, state: state, problems: [])
    }

    private func twiceADay(_ name: String) -> TaskItem { makeHabit(name) { $0.habit.twiceADay = true } }

    @Test func anOpenTaskOffersDoneNotTodayAndDelete() {
        let entries = full.entries(poolMenu, for: item(makeTask("Report")))
        #expect(entries.map(\.action) == [.done, .notToday, .delete])
        #expect(entries.allSatisfy { !$0.isCurrent })
    }

    /// Skip today and Not today belong to today's page.
    @Test func anotherDayOffersNeitherSkipNorNotToday() {
        let otherDay = ActionAvailability(capabilities: full.capabilities, isToday: false)
        #expect(otherDay.entries(poolMenu, for: item(makeTask("Report"))).map(\.action) == [.done, .delete])
        #expect(otherDay.entries(habitMenu, for: item(makeHabit("Water"))).map(\.action) == [.done])
    }

    @Test func aDoneTaskOffersUnmarkAndShowsDoneAsCurrent() {
        let entries = full.entries(poolMenu, for: item(makeTask("Report"), .marked(.done)))
        #expect(entries.map(\.action) == [.done, .unmark, .delete])
        #expect(entries.first { $0.action == .done }?.isCurrent == true)
    }

    /// Without Twice in the menu, Done on a twice-a-day habit done once goes on to Twice: it stays selectable.
    @Test func doneStaysSelectableOnATwiceADayHabitDoneOnce() {
        let done = item(twiceADay("Water"), .marked(.done))
        #expect(full.entries(habitMenu, for: done).first { $0.action == .done }?.isCurrent == false)
        #expect(full.entries(habitDayMenu, for: done).first { $0.action == .done }?.isCurrent == true)
        #expect(full.entries(habitMenu, for: item(makeHabit("Walk"), .marked(.done))).first { $0.action == .done }?.isCurrent == true)
    }

    /// A twice-a-day habit done once is still on today's timeline: Skip today puts off its second time too.
    @Test func skipTodayStaysOnATwiceADayHabitDoneOnce() {
        #expect(full.entries(habitMenu, for: item(twiceADay("Water"), .marked(.done))).map(\.action) == [.unmark, .done, .skipToday])
        #expect(full.entries(habitMenu, for: item(twiceADay("Water"), .marked(.twice))).map(\.action) == [.unmark, .done])
        #expect(full.entries(habitMenu, for: item(makeHabit("Walk"), .marked(.done))).map(\.action) == [.unmark, .done])
    }

    /// Twice is offered to twice-a-day habits (and to a day already marked Twice), never to other habits.
    @Test func twiceIsForTwiceADayHabits() {
        #expect(full.entries(habitDayMenu, for: item(makeHabit("Walk"))).map(\.action) == [.partial, .done])
        #expect(full.entries(habitDayMenu, for: item(twiceADay("Water"))).map(\.action) == [.partial, .done, .twice])
        let marked = full.entries(habitDayMenu, for: item(makeHabit("Walk"), .marked(.twice)))
        #expect(marked.map(\.action) == [.unmark, .partial, .done, .twice])
        #expect(marked.first { $0.action == .twice }?.isCurrent == true)
    }

    @Test func aQuantityHabitOffersAnAmountAndPartial() {
        let habit = makeHabit("Walk") { $0.habit.quantity = HabitQuantity(maximum: 10, step: 1) }
        let actions = TestConfig.actions.menus[ActionMenu.context(of: habit)].actions
        #expect(full.entries(actions, for: item(habit)).map(\.action) == [.setAmount, .partial, .skipToday])
        let attempted = full.entries(actions, for: item(habit, .marked(.partial)))
        #expect(attempted.map(\.action) == [.setAmount, .partial, .unmark, .skipToday])
        #expect(attempted.first { $0.action == .partial }?.isCurrent == true)
    }

    @Test func aRecordedQuantityCanBeEditedWithDone() {
        let habit = makeHabit("Read") { $0.habit.quantity = HabitQuantity(maximum: 10, step: 1) }
        let actions = full.habitRowEntries(habitDayMenu, for: item(habit, .marked(.done)))
        #expect(actions.map(\.action) == [.unmark, .partial, .done])
        #expect(actions.allSatisfy { !$0.isCurrent })

        let page = full.entries([.partial, .done, .twice], for: item(habit, .marked(.done)), allowsQuantityCompletion: true)
        #expect(page.map(\.action) == [.partial, .done])
        #expect(page.last?.isCurrent == false)

        let partial = full.habitRowEntries(habitDayMenu, for: item(habit, .marked(.partial)))
        #expect(partial.filter(\.isCurrent).map(\.action) == [.partial])
    }

    /// A store without a link to its own app has no Open in Obsidian; the rest of the menu stays.
    @Test func openInObsidianNeedsTheStoreToOpenItsItems() {
        let page: [ActionID] = [.archive, .openInObsidian, .delete]
        let withoutLinks = ActionAvailability(capabilities: StoreCapabilities(opensExternally: false, hasTrash: true))
        #expect(full.entries(page, for: nil).map(\.action) == page)
        #expect(withoutLinks.entries(page, for: nil).map(\.action) == [.archive, .delete])
    }

    // MARK: - Swipes (actions.json → swipes)

    private func swipes(_ kind: ActionSwipes, _ item: DayItem?, isToday: Bool = true) -> [ActionID] {
        let availability = ActionAvailability(capabilities: full.capabilities, isToday: isToday)
        return availability.swipe(TestConfig.actions.swipes[kind].trailing, for: item)
    }

    @Test func aSetAsideNoteComesBackWithAGreySwipeToTheLeft() {
        for (kind, action) in [(ActionSwipes.setAside, ActionID.returnToToday), (.setAsideTomorrow, .returnTomorrow)] {
            #expect(TestConfig.actions.swipes[kind].trailing == [action])
            #expect(TestConfig.actions.definition(action).swipeTint == TestConfig.actions.definition(.notToday).swipeTint)
        }
    }

    @Test func openAndFiledTasksOfferDelete() {
        #expect(swipes(.task, item(makeTask("Report"))) == [.delete])
        #expect(swipes(.listTask, item(makeTask("Report"))) == [.delete])
        #expect(swipes(.task, item(makeTask("Report", status: .done), .marked(.done))) == [.delete])
    }

    @Test func reviewSwipesPreserveTaskAndHabitActions() {
        #expect(swipes(.review, item(makeTask("Report"))) == [.notToday])
        #expect(swipes(.review, item(makeHabit("Walk"))) == [.skipToday])
        #expect(swipes(.review, item(makeHabit("Bins") { $0.habit.repeatable = true })) == [.skipToday])
        #expect(TestConfig.actions.definition(.notToday).swipeTint == ColorToken.swipeNeutral.rawValue)
        #expect(TestConfig.actions.definition(.skipToday).swipeTint == ColorToken.swipeNeutral.rawValue)
    }

    @Test func archiveOffersDelete() {
        #expect(swipes(.archivedTask, item(makeTask("Old", status: .archived))) == [.delete])
        #expect(swipes(.archivedHabit, item(makeHabit("Old"))) == [.delete])
    }

    /// Unworm only for a member of the shown day's worm.
    @Test func unwormForAWormMember() {
        let pool = ActionAvailability(capabilities: full.capabilities, worms: [DayWorm(id: "w", members: ["Milk", "Bank"])])
        #expect(pool.isAvailable(.unworm, for: item(makeTask("Bank"))))
        #expect(!pool.isAvailable(.unworm, for: item(makeTask("Report"))))
    }
}
