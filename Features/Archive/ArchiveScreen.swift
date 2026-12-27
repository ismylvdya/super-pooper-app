import ListEngineChumbulev
import SwiftUI

/// Archived tasks and habits, in separate sections. A tap opens the item and a left swipe sends it to the trash.
/// When the list empties, the page closes.
struct ArchiveScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.chipOrder) private var chipOrder
    @Environment(\.actions) private var registry
    @State private var pendingAction: PendingAction?

    var body: some View {
        EnginePageScaffold(title: L10n.string("archive.title")) { header, onScroll in
            ReorderableList(sections: .constant(sections), look: "lists", actions: menu, swipes: swipes, features: .filedNotes,
                            onTap: { router.open(.task($0.id)) }, onScroll: onScroll, header: header) { item in
                ListRowContent(title: item.task.name, chips: RowChip.listChips(for: item, order: chipOrder, context: model.context(), icons: icons, tokens: tokens),
                               icon: item.task.isStarted ? .app(icons[.started]) : nil,
                                  iconColor: ThemeColor(tokens.uiColor(.systemBlue)), iconGap: ListTheme.taskIconGap(started: item.task.isStarted),
                                  titleColor: item.task.isHabit ? ThemeColor(tokens.habitNameColor(item.task)) : nil)
            }
            .ignoresSafeArea()
        }
        .searchOnTitleHold { router.open(.search(.archive)) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PageMoreMenu(search: { router.open(.search(.archive)) }, accessibilityID: "archive.more", includesSettings: true)
            }
        }
        .onChange(of: model.archivedNotesCount == 0) { _, isEmpty in
            if isEmpty { router.popToRoot() }
        }
        .actionConfirmation($pendingAction) { handler.run($0) }
    }

    private var sections: [ListSection<DayItem>] {
        let tasks = model.archivedTasks
        let habits = model.archivedHabits
        if tasks.isEmpty && habits.isEmpty {
            return [ListSection(id: "tasks", title: "", items: [])]
        }
        return [("tasks", "archive.tasks", tasks), ("habits", "archive.habits", habits)]
            .filter { !$0.2.isEmpty }
            .map { ListSection(id: $0.0, title: L10n.string($0.1), items: $0.2.map(DayItem.init(listed:))) }
    }

    private func menu(_ item: DayItem) -> [ListAction] {
        engine.menu(item.task.isHabit ? .habitArchiveRow : .archiveRow, for: item, isToday: false)
    }

    private func swipes(_ item: DayItem) -> ListSwipes {
        engine.swipes(item.task.isHabit ? .archivedHabit : .archivedTask, for: item, isToday: false)
    }

    private var engine: EngineActions {
        EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { handler.handle($0, taskName: $1) }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL) { pendingAction = $0 }
    }
}
