import Testing
@testable import SuperPooperApp

@MainActor
struct HabitQuantityDraftTests {
    @Test func theWheelStartsAtUnmarkAndSavingZeroClearsTheAmount() async throws {
        let range = HabitQuantity(maximum: 6, step: 2)
        let habit = makeHabit("Read") { $0.habit.quantity = range }
        let model = try #require(PreviewModel.make(tasks: [habit])).model
        let day = model.context().today
        #expect(await model.setHabitQuantity(habit.name, on: day, to: 3))

        let draft = HabitQuantityDraft(habit: habit, day: day, range: range, model: model)
        #expect(draft.values == [0, 1, 3, 5, 6])
        #expect(draft.amount == 0)
        #expect(model.task(named: habit.name)?.quantityEntry(on: day) == .amount(3))

        #expect(await draft.save(0))
        #expect(model.task(named: habit.name)?.quantityEntry(on: day) == nil)
    }
}
