import SwiftUI
import UIKit

/// Everything about one note, editable. A task shows its status, date, links and text;
/// a habit shows its history, statistics, options, repeat rule and reminders.
/// The page keeps the current name itself, so renaming works wherever it was opened
/// (main stack, the Habits tab or the morning review sheet); after a delete it closes itself.
struct TaskPageScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    let taskName: String
    @State private var renamedTo: String?
    @State private var hasEdited = false
    @State private var pendingAction: PendingAction?
    @State private var quantityDraft: HabitQuantityDraft?

    private var currentName: String { renamedTo ?? taskName }

    var body: some View {
        if let task = model.task(named: currentName) {
            let editor = TaskEditor.note(task, model: model) { hasEdited = true }
            PageScaffold(title: task.name, titleView: AnyView(HeaderNameField(task: task, onEdit: { hasEdited = true }) {
                renamedTo = $0
            })) {
                if task.isHabit {
                    HabitSections(editor: editor)
                } else {
                    TaskSections(editor: editor)
                }
            }
            .background {
                BackIndicator(image: hasEdited ? UIImage(systemName: icons[.markDone])?
                    .withTintColor(tokens.uiColor(.systemBlue), renderingMode: .alwaysOriginal) : nil)
                    .allowsHitTesting(false)
            }
            .onChange(of: task) { _, _ in hasEdited = true }
            .onChange(of: model.subtasks(of: task.name)) { _, _ in hasEdited = true }
            .onChange(of: model.noteBody(task.name)?.text) { old, new in
                if let old, let new, old != new { hasEdited = true }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ActionMenuButton(menu: .page(of: task), item: task.isHabit ? DayItem(habit: task, on: model.context().today) : DayItem(listed: task), accessibilityID: "taskPage.more") {
                        if $0.id == .done, let range = task.habit.quantityTracking {
                            quantityDraft = HabitQuantityDraft(habit: task, day: model.context().today, range: range, model: model)
                        } else {
                            handler.handle($0, taskName: task.name)
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(presenting: $quantityDraft)) {
                if let quantityDraft {
                    VStack {
                        HabitQuantityPicker(draft: quantityDraft, commitsOnDisappear: false)
                        Button("action.done") {
                            hasEdited = true
                            quantityDraft.commit()
                            self.quantityDraft = nil
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .presentationDetents([.medium])
                }
            }
            .actionConfirmation($pendingAction) { handler.run($0.action, taskName: $0.taskName) }
        } else if model.trashedNote(named: currentName) != nil {
            // The note was deleted while its page was open, or the page was opened by its link: it waits in the trash.
            EmptyStateView(icon: .trash, title: "taskPage.trashed.title", message: "taskPage.trashed.message")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        ActionMenuButton(menu: .trashedPage, accessibilityID: "taskPage.more") {
                            handler.handle($0, taskName: currentName)
                        }
                    }
                }
        } else {
            EmptyStateView(icon: .problem, title: "taskPage.missing.title", message: "taskPage.missing.message")
                .task { await model.refreshTrash() }
        }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL, requestConfirmation: { pendingAction = $0 },
                          afterDelete: { dismiss() })
    }
}
