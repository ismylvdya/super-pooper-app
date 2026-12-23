import Testing
@testable import SuperPooperApp

@MainActor
struct HabitQuantityDraftTests {
    @Test func theWheelStartsAtTheRecordedAmountAndSavingZeroClearsIt() async throws {
        let range = HabitQuantity(maximum: 6, step: 2)
        let habit = makeHabit("Read") { $0.habit.quantity = range }
        let model = try #require(PreviewModel.make(tasks: [habit])).model
        let day = model.context().today
        let unmarked = HabitQuantityDraft(habit: habit, day: day, range: range, model: model)
        #expect(unmarked.amount == 0)
        #expect(await model.setHabitQuantity(habit.name, on: day, to: 3))

        let updated = try #require(model.task(named: habit.name))
        let draft = HabitQuantityDraft(habit: updated, day: day, range: range, model: model)
        #expect(draft.values == [0, 1, 3, 5, 6])
        #expect(draft.amount == 3)
        let revisedRange = HabitQuantity(maximum: 2, step: 1)
        let revised = HabitQuantityDraft(habit: updated, day: day, range: revisedRange, model: model)
        #expect(revised.values == [0, 1, 2, 3])
        #expect(revised.amount == 3)
        #expect(model.task(named: habit.name)?.quantityEntry(on: day) == .amount(3))

        #expect(await draft.save(0))
        #expect(model.task(named: habit.name)?.quantityEntry(on: day) == nil)
    }
}
