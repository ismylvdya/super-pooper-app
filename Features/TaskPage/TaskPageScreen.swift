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
    @Environment(\.tokens) private var tokens
    @Environment(\.displayScale) private var scale
    let taskName: String
    @State private var renamedTo: String?
    @State private var titleHasEdits = false
    @State private var pendingEdits = 0
    @State private var failedEdit = false
    @State private var relatedEdit = false
    @State private var pendingAction: PendingAction?
    @State private var quantityDraft: HabitQuantityDraft?
    @State private var quantitySaved = false
    @State private var isPerformingAction = false
    @State private var isOnscreen = false

    private static let closingActions: Set<ActionID> = [.done, .start, .partial, .archive, .delete]

    private var currentName: String { renamedTo ?? taskName }

    private var awaitsSave: Bool {
        titleHasEdits || model.hasPendingBody(of: currentName) || pendingEdits > 0 || failedEdit || relatedEdit
    }

    var body: some View {
        ZStack { page }
            .onAppear { isOnscreen = true }
            .onDisappear { isOnscreen = false }
    }

    @ViewBuilder private var page: some View {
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
                BackIndicator(image: awaitsSave
                              ? TemplateGlyph.symbol("checkmark", extent: tokens.bar(.backGlyphHeight),
                                                     along: .vertical, scale: scale, weight: .semibold)
                              : nil)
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
                    .disabled(isPerformingAction)
                }
            }
            .sheet(isPresented: Binding(presenting: $quantityDraft), onDismiss: finishQuantity) {
                if let quantityDraft {
                    VStack {
                        HabitQuantityPicker(draft: quantityDraft, commitsOnDisappear: false)
                        Button("action.done") {
                            saveQuantity(quantityDraft, for: task.name)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isPerformingAction)
                    }
                    .presentationDetents([.medium])
                    .interactiveDismissDisabled(isPerformingAction)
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

    private func performMutation(_ action: ActionDefinition, name: String) async {
        guard Self.closingActions.contains(action.id) else {
            await model.performOfferingUndo(action, on: name)
            return
        }
        guard !isPerformingAction else { return }
        isPerformingAction = true
        defer { isPerformingAction = false; relatedEdit = false }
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
            quantitySaved = true
            quantityDraft = nil
        }
    }

    private func finishQuantity() {
        guard quantitySaved else { return }
        quantitySaved = false
        if isOnscreen { dismiss() }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL, requestConfirmation: { pendingAction = $0 },
                          performMutation: performMutation)
    }
}
