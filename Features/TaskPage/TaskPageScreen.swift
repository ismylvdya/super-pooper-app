import SwiftUI

/// Everything about one note, editable. A task shows its status, date, links and text;
/// a habit shows its history, statistics, options, repeat rule and reminders.
/// The page keeps the current name itself, so renaming works wherever it was opened
/// (main stack, the Habits tab or the morning review sheet).
struct TaskPageScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    let taskName: String
    @State private var renamedTo: String?
    @State private var titleDraft: String?
    @State private var pendingAction: PendingAction?
    @State private var isPerformingAction = false
    @State private var isOnscreen = false

    private static let closingActions: Set<ActionID> = [.done, .start, .partial, .twice, .archive, .delete, .returnFromDone]

    private var currentName: String { renamedTo ?? taskName }

    var body: some View {
        ZStack { page }
            .onAppear { isOnscreen = true }
            .onDisappear { isOnscreen = false }
    }

    @ViewBuilder private var page: some View {
        if let task = model.task(named: currentName) {
            let editor = TaskEditor.note(task, model: model)
            let parent = task.projects.first.flatMap(model.task(named:))
            PageScaffold(title: titleDraft ?? task.name,
                         titleView: AnyView(HeaderNameField(task: task, onReturn: { dismiss() },
                                                          onRenamed: { renamedTo = $0 }, draft: $titleDraft))) {
                if let parent { ParentTaskPill(name: parent.name) }
                if task.isHabit {
                    HabitSections(editor: editor)
                } else {
                    TaskSections(editor: editor)
                }
            }
            .searchOnTitleHold { router.open(.search(.tasks)) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ActionMenuButton(menu: task.status == .done ? .filedTask : .page(of: task),
                                     item: task.isHabit ? DayItem(habit: task, on: model.context().today) : DayItem(listed: task),
                                     accessibilityID: "taskPage.more",
                                     onQuantityCommit: { saveQuantity($0, for: task.name) }) {
                        handler.handle($0, taskName: task.name)
                    }
                    .disabled(isPerformingAction)
                }
            }
            .actionConfirmation($pendingAction) {
                handler.run($0.action, taskName: $0.taskName)
            }
        } else if let note = model.trashedNote(named: currentName) {
            StoredNotePage(source: .trash(note.id))
        } else {
            EmptyStateView(icon: .problem, title: "taskPage.missing.title", message: "taskPage.missing.message")
                .task { await model.refreshTrash() }
        }
    }

    private func performMutation(_ action: ActionDefinition, name: String) async {
        guard Self.closingActions.contains(action.id) else {
            await model.performOfferingUndo(action, on: name)
            return
        }
        guard !isPerformingAction else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        guard await model.flushBody(of: name), await model.performOfferingUndo(action, on: name) else { return }
        if isOnscreen { dismiss() }
    }

    private func saveQuantity(_ draft: HabitQuantityDraft, for name: String) {
        guard !isPerformingAction else { return }
        isPerformingAction = true
        let amount = draft.amount
        Task {
            defer { isPerformingAction = false }
            guard await model.flushBody(of: name), await draft.save(amount) else { return }
            if isOnscreen { dismiss() }
        }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL, requestConfirmation: { pendingAction = $0 },
                          performMutation: performMutation)
    }
}
