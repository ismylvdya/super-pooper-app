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
    var amount: Int {
        didSet { if amount != oldValue { hasAdjusted = true } }
    }
    private var hasAdjusted = false
    private var submitted = false
    private(set) var isSaving = false

    init(habit: TaskItem, day: LocalDate, range: HabitQuantity, model: AppModel) {
        habitName = habit.name
        self.day = day
        self.model = model
        let recorded = habit.quantityEntry(on: day)?.amount ?? 0
        let options = [0] + range.values
        values = options.contains(recorded) ? options : (options + [recorded]).sorted()
        amount = recorded
    }

    func commit(using submit: ((HabitQuantityDraft) -> Void)? = nil) {
        guard hasAdjusted else { return }
        if let submit {
            submit(self)
        } else {
            let selected = amount
            Task { await save(selected) }
        }
    }

    @discardableResult
    func save(_ selected: Int) async -> Bool {
        guard !submitted, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        if selected > 0, model.task(named: habitName)?.quantityEntry(on: day) == .amount(selected) {
            submitted = true
        } else {
            submitted = await model.setHabitQuantity(habitName, on: day, to: selected == 0 ? nil : selected)
        }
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

    static func menu(habit: TaskItem, day: LocalDate, range: HabitQuantity, model: AppModel,
                     onCommit: ((HabitQuantityDraft) -> Void)? = nil) -> ListAction.Child {
        let draft = HabitQuantityDraft(habit: habit, day: day, range: range, model: model)
        return .init(content: AnyView(HabitQuantityPicker(draft: draft, commitsOnDisappear: false))) {
            draft.commit(using: onCommit)
        }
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
