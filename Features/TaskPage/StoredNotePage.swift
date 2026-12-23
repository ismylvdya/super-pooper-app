import SwiftUI

/// A note kept in Done or Trash. Restore actions address the stored record, even if an active note has the same name.
struct StoredNotePage: View {
    enum Source: Hashable {
        case done(TaskID)
        case trash(String)
    }

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.actions) private var actions
    let source: Source
    @State private var descriptionText: String?
    @State private var couldNotRead = false
    @State private var pendingAction: PendingAction?
    @State private var deletingTrash = false

    var body: some View {
        page.onChange(of: isPresent) { _, exists in
            if !exists { dismiss() }
        }
    }

    @ViewBuilder private var page: some View {
        switch source {
        case .done(let id):
            if let task = model.filedTasks.first(where: { $0.id == id }) {
                detail(name: task.name, task: task, status: StatusText.title(.done))
                    .searchOnTitleHold(usesUIKitRecognizer: false) { router.open(.search(.list("done"))) }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            ActionMenuButton(menu: .filedTask, item: DayItem(listed: task),
                                             accessibilityID: "taskPage.more", searchScope: .list("done")) {
                                handler.handle($0, filed: task)
                            }
                        }
                    }
                    .task(id: id) {
                        do { descriptionText = try await model.filedText(task) }
                        catch { couldNotRead = !Task.isCancelled }
                    }
                    .actionConfirmation($pendingAction) { handler.run($0) }
            } else {
                missing.task { await model.openList("done") }
            }
        case .trash(let id):
            if let note = model.trashedNotes.first(where: { $0.id == id }) {
                detail(name: note.name, task: note.task, status: L10n.string("trash.title"))
                    .searchOnTitleHold(usesUIKitRecognizer: false) { router.open(.search(.trash)) }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            PageMoreMenu(search: { router.open(.search(.trash)) }, accessibilityID: "taskPage.more", includeHistory: false) {
                                trashActions(note)
                            }
                        }
                    }
                    .task(id: id) { descriptionText = await model.trashedText(note) }
                    .alert("trash.delete.title", isPresented: $deletingTrash) {
                        Button("trash.delete", role: .destructive) { Task { await model.deletePermanently(note) } }
                        Button("common.cancel", role: .cancel) {}
                    } message: {
                        Text(L10n.format("trash.delete.message", note.name))
                    }
            } else {
                missing.task { await model.refreshTrash() }
            }
        }
    }

    private var missing: some View {
        EmptyStateView(icon: .problem, title: "taskPage.missing.title", message: "taskPage.missing.message")
    }

    private func detail(name: String, task: TaskItem?, status: String) -> some View {
        PageScaffold(title: name) {
            PlateSection(header: "taskPage.note") {
                if couldNotRead {
                    Label("taskPage.note.unavailable", systemImage: icons[.problem])
                } else {
                    Text(verbatim: descriptionText ?? "")
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, minHeight: tokens.uiFont(.rowTitle).lineHeight, alignment: .leading)
                }
            }
            PlateSection(header: "taskPage.properties") {
                LabeledContent("taskPage.status", value: status)
                if let due = task?.ownDue {
                    Label {
                        Text(DateText.format(due.day, .dateTime.month(.abbreviated).day().year(), calendar: model.calendar))
                        if let time = due.time { Text(time.string) }
                    } icon: {
                        Image(systemName: icons[.due])
                    }
                }
                if task?.isHighPriority == true {
                    Label("taskPage.chip.high", systemImage: icons[.high])
                        .foregroundStyle(tokens.color(.high))
                }
            }
        }
    }

    private var isPresent: Bool {
        switch source {
        case .done(let id): model.filedTasks.contains { $0.id == id }
        case .trash(let id): model.trashedNotes.contains { $0.id == id }
        }
    }

    private func trashActions(_ note: TrashedNote) -> some View {
        let restore = actions.definition(.restoreFromTrash)
        return Section {
            Button {
                Haptics.play(restore.haptic)
                Task { await model.restore(note) }
            } label: {
                Label("trash.restore", systemImage: restore.icon)
            }
            Button(role: .destructive) {
                deletingTrash = true
            } label: {
                ActionLabel(action: actions.definition(.delete), title: "trash.delete")
            }
        }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL) { pendingAction = $0 }
    }
}
