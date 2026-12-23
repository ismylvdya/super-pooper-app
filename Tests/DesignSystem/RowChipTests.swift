import Foundation
import Testing
@testable import SuperPooperApp

/// The chips of a pool row: a task waiting for another one shows only the link chip, not a grey row; chips follow
/// the order from the settings.
struct RowChipTests {
    private func chips(_ item: DayItem, order: [String] = TestConfig.defaults.pool.chipOrder) -> [String] {
        RowChip.chips(for: item, order: RowChipKind.ordered(order)).map(\.id)
    }
    /// One table of looks: a property has the same icon and color in a row's chips, the chip order and the review.
    @Test func aPropertyLooksTheSameEverywhere() {
        #expect(ChipLook.pleasant.tint == .heart)
        #expect(ChipLook.needEnergy.tint == .energy)
        #expect(ChipLook.pleasant.icon == .pleasant)
        #expect(ToggleChip(.pleasant, isOn: true) {}.tint == .heart)
    }


    /// High priority is no chip at the end of the row: the red fill marks it (.25226, D-184).
    @Test func highPriorityHasNoChip() {
        let item = DayItem(task: makeTask("Call the bank") { $0.isHighPriority = true }, state: .open, problems: [])
        #expect(chips(item, order: ["high", "feel"]).isEmpty)
        #expect(!TestConfig.defaults.pool.chipOrder.contains("high"))
    }

    /// The morning review shows right of the name only the chips that cannot be changed there: a habit or a repeatable
    /// task, overdue, a problem; the feel stays among its chips below (D-185).
    @Test func theReviewShowsOnlyIndicatorsBesideTheName() {
        #expect(RowChipKind.allCases.filter(\.isIndicator) == [.problem, .habit, .description])
        let task = makeTask("Stretch") { $0.status = .habit; $0.feel = .pleasant }
        let item = DayItem(task: task, state: .open, problems: [.recurrenceWithoutStart])
        let shown = RowChip.chips(for: item, order: RowChipKind.allCases.filter(\.isIndicator)).map(\.kind)
        #expect(shown == [.problem, .habit])
    }

    @Test func datedRowsUseOneCalendarWithAnOverdueTint() {
        let context = TestCalendar.context()
        let order = RowChipKind.ordered(["overdue", "date"])
        #expect(order.first == .date)
        #expect(RowChipKind.date.looks == [.date])

        func show(_ day: LocalDate?, inherited: Bool = false) -> [RowChip] {
            let task = makeTask("Read") {
                $0.due = day.map { TaskDue(day: $0) }
                $0.inheritsDueDate = inherited
            }
            return RowChip.chips(for: DayItem(listed: task), order: order, context: context)
        }

        let overdue = show(context.today.adding(days: -1))
        #expect(overdue.map(\.kind) == [.date])
        #expect(overdue.map(\.look.icon) == [.due])
        #expect(overdue.first?.look.tint == .pastDateIcon)
        #expect(show(context.today).first?.look.tint == .dateIcon)
        #expect(show(context.today.adding(days: 1)).first?.look.tint == .dateIcon)
        #expect(show(context.today, inherited: true).isEmpty)
        #expect(show(nil).isEmpty)
    }

    @Test func descriptionIconReflectsTheLoadedNote() {
        let task = makeTask("Read") { $0.hasDescription = true }
        #expect(chips(DayItem(listed: task), order: ["description"]) == ["description"])
        #expect(chips(DayItem(listed: makeTask("Write")), order: ["description"]).isEmpty)
        #expect(ChipLook.description.tint == .descriptionIcon)
    }

    /// The page peek measures the rows' last chip by its kind's icon: the same icon the row draws; the chip order in
    /// the settings shows every look a kind can have.
    @MainActor @Test func aChipKindNamesTheIconItsChipShows() {
        let task = makeTask("Stretch") { $0.status = .habit; $0.isHighPriority = true; $0.feel = .needEnergy }
        let item = DayItem(task: task, state: .open, problems: [.recurrenceWithoutStart])
        for chip in RowChip.chips(for: item, order: RowChipKind.allCases) {
            #expect(chip.look.icon == chip.kind.icon)
            #expect(chip.kind.looks.contains(chip.look))
        }
        let pleasant = DayItem(task: makeTask("Bake") { $0.feel = .pleasant }, state: .open, problems: [])
        #expect(RowChip.chips(for: pleasant, order: [.feel]).map(\.look) == [.pleasant])
        let icons = TestConfig.decode(IconSet.self, "icons.json")
        #expect(Chip.width(of: .habit, tokens: TestConfig.tokens, icons: icons, scale: 3) > TestConfig.tokens.space(.chipHorizontal) * 2)
    }

}
