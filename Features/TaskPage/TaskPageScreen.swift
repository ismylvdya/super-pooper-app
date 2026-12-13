import SwiftUI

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
    let taskName: String
    @State private var renamedTo: String?
    @State private var titleHasEdits = false
    @State private var pendingEdits = 0
    @State private var failedEdit = false
    @State private var relatedEdit = false
    @State private var pendingAction: PendingAction?
    @State private var quantityDraft: HabitQuantityDraft?

    private var currentName: String { renamedTo ?? taskName }

    private var awaitsSave: Bool {
        titleHasEdits || model.hasPendingBody(of: currentName) || pendingEdits > 0 || failedEdit || relatedEdit
    }

    var body: some View {
        if let task = model.task(named: currentName) {
            let editor = TaskEditor.note(task, model: model, onEdit: { pendingEdits += 1 },
                                         onFinish: { saved in
                pendingEdits -= 1
                failedEdit = !saved
            }, onRelatedEdit: { relatedEdit = true })
            PageScaffold(title: task.name, titleView: AnyView(HeaderNameField(task: task, onEdit: { titleHasEdits = $0 }) {
                renamedTo = $0
            })) {
                if task.isHabit {
                    HabitSections(editor: editor)
                } else {
                    TaskSections(editor: editor)
                }
            }
            .background {
                BackButtonTint(background: awaitsSave ? tokens.uiColor(.systemBlue) : nil,
                               diameter: tokens.bar(.barButton), onBack: { dismiss() })
                    .allowsHitTesting(false)
            }
            .onChange(of: task) { _, _ in relatedEdit = false }
            .onChange(of: model.subtasks(of: task.name)) { _, _ in relatedEdit = false }
            .onChange(of: model.successfulSyncs) { _, _ in
                relatedEdit = false
                failedEdit = false
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ActionMenuButton(menu: .page(of: task), item: task.isHabit ? DayItem(habit: task, on: model.context().today) : DayItem(listed: task), accessibilityID: "taskPage.more") {
                        if $0.id == .done, let range = task.habit.quantityTracking {
                            quantityDraft = HabitQuantityDraft(habit: task, day: model.context().today, range: range, model: model)
                        } else {
                            if $0.id != .openInObsidian, $0.id != .delete, !model.needsConfirmation($0) { relatedEdit = true }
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
                            relatedEdit = true
                            quantityDraft.commit()
                            self.quantityDraft = nil
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .presentationDetents([.medium])
                }
            }
            .actionConfirmation($pendingAction) {
                if $0.action.id != .delete { relatedEdit = true }
                handler.run($0.action, taskName: $0.taskName)
            }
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
