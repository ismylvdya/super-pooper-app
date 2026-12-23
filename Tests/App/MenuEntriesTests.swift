import Foundation
import Testing
@testable import SuperPooperApp

/// A menu's frequent actions come first and the rarer ones (`actions.json` → `more`) are marked to stand under a divider.
@MainActor
struct MenuEntriesTests {
    @Test func theRarerActionsComeLastAndAreMarked() throws {
        let model = try #require(PreviewModel.make()).model
        let entries = model.menuEntries(.habitNotification, for: nil)
        #expect(entries.map(\.action.id) == [.done, .skipToday, .snooze])
        #expect(entries.map(\.isMore) == [false, false, true])
    }

    @Test func habitsRowShowsAllMarksAndDisablesOnlyTheCurrentOne() throws {
        let model = try #require(PreviewModel.make()).model
        let regular = makeHabit("Walk")
        let repeatable = makeHabit("Water") { $0.habit.repeatable = true }
        let quantified = makeHabit("Read") { $0.habit.quantity = HabitQuantity(maximum: 10, step: 1) }
        let twice = makeHabit("Stretch") { $0.habit.twiceADay = true }

        for (task, actions) in [(regular, [.unmark, .partial, .done] as [ActionID]),
                                (repeatable, [.unmark, .partial, .done]),
                                (quantified, [.unmark, .partial, .done]),
                                (twice, [.unmark, .partial, .done, .twice])] {
            for action in actions {
                let state = action.habitMark.map(DayItemState.marked) ?? .open
                let item = DayItem(task: task, state: state, problems: [])
                let entries = model.menuEntries(.habitsRow, for: item)
                #expect(entries.map(\.action.id) == actions)
                #expect(entries.filter(\.isCurrent).map(\.action.id) == [action])
                #expect(entries.allSatisfy { !$0.isMore })
            }
        }
    }

    @Test func aPreviouslyTwiceHabitHasDoneSelectedWhenTwiceIsOff() throws {
        let model = try #require(PreviewModel.make()).model
        let item = DayItem(task: makeHabit("Walk"), state: .marked(.twice), problems: [])
        let entries = model.menuEntries(.habitsRow, for: item)
        #expect(entries.map(\.action.id) == [.unmark, .partial, .done])
        #expect(entries.filter(\.isCurrent).map(\.action.id) == [.done])
    }

    @Test func aMenuWithoutMoreDecodesAllActionsAsFrequent() throws {
        let definition = try JSONDecoder().decode(MenuDefinition.self, from: Data(#"{"actions": ["done", "delete"]}"#.utf8))
        #expect(definition.frequent == [.done, .delete])
        #expect(definition.more.isEmpty)
        let split = try JSONDecoder().decode(MenuDefinition.self, from: Data(#"{"actions": ["done"], "more": ["snooze"]}"#.utf8))
        #expect(split.actions == [.done, .snooze])
    }
}
