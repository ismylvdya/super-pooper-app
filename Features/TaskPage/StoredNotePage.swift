import SwiftUI

/// A note kept in Done, addressed by its filed record ID.
struct StoredNotePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    let id: TaskID
    @State private var descriptionText: String?
    @State private var couldNotRead = false
    @State private var pendingAction: PendingAction?

    var body: some View {
        page.onChange(of: isPresent) { _, exists in
            if !exists { dismiss() }
        }
    }

    @ViewBuilder private var page: some View {
        if let task = model.filedTasks.first(where: { $0.id == id }) {
            detail(name: task.name, task: task, status: StatusText.title(.done))
                .searchOnTitleHold { router.open(.search(.list("done"))) }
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

    private var isPresent: Bool { model.filedTasks.contains { $0.id == id } }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL) { pendingAction = $0 }
    }
}
