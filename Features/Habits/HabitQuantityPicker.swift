import ListEngineChumbulev
import SwiftUI

/// Until its owner commits, turning the wheel only edits this draft.
@MainActor
@Observable
final class HabitQuantityDraft {
    private let habitName: String
    private let day: LocalDate
    private let model: AppModel
    let values: [Int]
    var amount = 0 {
        didSet { if amount != oldValue { hasAdjusted = true } }
    }
    private var hasAdjusted = false
    private var submitted = false
    private(set) var isSaving = false

    init(habit: TaskItem, day: LocalDate, range: HabitQuantity, model: AppModel) {
        habitName = habit.name
        self.day = day
        self.model = model
        values = [0] + range.values
    }

    func commit() {
        guard hasAdjusted else { return }
        let selected = amount
        Task { await save(selected) }
    }

    @discardableResult
    func save(_ selected: Int) async -> Bool {
        guard !submitted, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        submitted = await model.setHabitQuantity(habitName, on: day, to: selected == 0 ? nil : selected)
        return submitted
    }
}

struct HabitQuantityPicker: View {
    @State private var draft: HabitQuantityDraft
    private let commitsOnDisappear: Bool

    init(habit: TaskItem, day: LocalDate, range: HabitQuantity, model: AppModel) {
        self.init(draft: HabitQuantityDraft(habit: habit, day: day, range: range, model: model), commitsOnDisappear: true)
    }

    init(draft: HabitQuantityDraft, commitsOnDisappear: Bool) {
        _draft = State(initialValue: draft)
        self.commitsOnDisappear = commitsOnDisappear
    }

    static func menu(habit: TaskItem, day: LocalDate, range: HabitQuantity, model: AppModel) -> ListAction.Child {
        let draft = HabitQuantityDraft(habit: habit, day: day, range: range, model: model)
        return .init(content: AnyView(HabitQuantityPicker(draft: draft, commitsOnDisappear: false)), commit: draft.commit)
    }

    var body: some View {
        @Bindable var draft = draft
        Picker("habitPage.quantity.amount", selection: $draft.amount) {
            ForEach(draft.values, id: \.self) { value in
                Text(verbatim: value == 0 ? "-" : value.formatted(.number)).tag(value)
            }
        }
        .labelsHidden()
        .pickerStyle(.wheel)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { if commitsOnDisappear { draft.commit() } }
    }
}
