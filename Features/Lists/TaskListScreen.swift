import ListEngineChumbulev
import MenuEngineChumbulev
import SwiftUI

/// One list of the Lists page, a list of the list engine: its tasks by planning level, a section each, searchable from the
/// bar's "…" or a hold of its title (`SearchPage`). A tap opens a task, a long press opens its menu, and a left swipe
/// deletes it. Carried, a row moves anywhere; over the list's right part it becomes the subtask
/// of the row above, over its left part it leaves its family. The tab bar's "+" carried over the list opens its place
/// there (a subtask's over the right part) and opens the new task's page
/// for that spot. The filed tasks, newest first, stand at the end as they are. Pulled down, it syncs.
struct TaskListScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.actions) private var registry
    @Environment(\.openURL) private var openURL
    @Environment(\.chipOrder) private var chipOrder
    @Environment(\.displayScale) private var displayScale
    let listID: String
    @State private var pendingAction: PendingAction?
    @State private var dropIn = ListDropIn()
    @State private var orderCommit = ListOrderCommit<ListedRow>()

    var body: some View {
        let list = model.config.lists.list(listID)
        let contents = model.listContents(listID, query: "")
        let rows = sections(contents)
        EnginePageScaffold(title: L10n.string(list?.title ?? "lists.title")) { header, onScroll in
            ReorderableList(sections: Binding(get: { rows }, set: { moved($0) }), look: "lists",
                            actions: menu, traits: traits, swipes: swipes, onNest: nested, dropIn: dropIn,
                            onDropIn: { newItemDropped($0, contents: contents) },
                            features: listID == "done" ? .filedNotes.union([.carry, .crossSection, .nesting, .treeLines, .autoscroll]) : .all.subtracting([.crossList, .crossSection, .renameSections]),
                            lockedSections: listID == "done" ? ["pending-subtasks"] : [],
                            onTap: { row in
                                router.open(row.filed.map { .filedTask($0.id) } ?? .task(row.item.id))
                            },
                            onRefresh: {
                                await model.sync()
                                await model.openList(listID)
                            }, onScroll: onScroll, header: header) { row($0) }
        }
            .engineNewItem(dropIn, owner: "list.\(listID)") { router.path.last == .list(listID) }
            .overlay { if contents.isEmpty { Text("lists.empty").foregroundStyle(tokens.color(.secondaryText)) } }
            .searchOnTitleHold { router.open(search) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PageMoreMenu(search: { router.open(search) }, accessibilityID: "list.more", includesSettings: true)
                }
            }
            .task { await model.openList(listID) }
            .actionConfirmation($pendingAction) { handler.run($0) }
    }

    private static let filedPrefix = "filed-day:"

    /// The search of this list: its own tasks.
    private var search: Route { .search(.list(listID)) }

    /// Open lists group by planning level. Done combines completed parents and filed tasks in date order.
    private func sections(_ contents: TaskListContents) -> [ListSection<ListedRow>] {
        if listID == "done" {
            return doneSections(contents)
        }
        if contents.groups.isEmpty {
            let status = model.config.lists.list(listID)?.filter.statuses.first ?? .thisWeek
            return [ListSection(id: Self.key(status), title: "", items: [])]
        }
        let shown = Set(contents.groups.flatMap(\.tasks).map(\.name.noteName))
        return contents.groups.map { group in
            ListSection(id: Self.key(group.status), title: contents.namesLevels ? StatusText.title(group.status) : "",
                        items: SubtaskNesting.nested(group.tasks.map(DayItem.init(listed:))).map { item in
                            var item = item
                            item.project = ShownParent.parent(of: item.task, shown: shown)
                            return ListedRow(item: item)
                        })
        }
    }

    private func doneSections(_ contents: TaskListContents) -> [ListSection<ListedRow>] {
        let pending = contents.groups.flatMap(\.tasks).compactMap { task -> ListedRow? in
            guard let parent = task.projects.first, hasUncheckedAncestor(parent) else { return nil }
            var item = DayItem(listed: task)
            item.project = parent
            return ListedRow(item: item)
        }
        let groups = Dictionary(grouping: contents.filed, by: \.completedDate)
        let days = groups.keys.sorted { ($0?.isoString ?? "") > ($1?.isoString ?? "") }
        var result: [ListSection<ListedRow>] = []
        if !pending.isEmpty {
            result.append(ListSection(id: "pending-subtasks", title: L10n.string("lists.donePendingSubtasks"), items: pending))
        }
        result += days.map { day in
            let title = day?.isoString ?? L10n.string("lists.doneUndated")
            let rows = groups[day, default: []].map { task in
                var item = DayItem(listed: task)
                item.depth = task.filedDepth ?? 0
                if task.filedParentID == nil { item.project = task.projects.first }
                return ListedRow(item: item, filed: task)
            }
            return ListSection(id: Self.filedPrefix + (day?.isoString ?? ""), title: title, items: rows)
        }
        return result
    }

    private func hasUncheckedAncestor(_ name: String) -> Bool {
        let today = model.context().today
        var seen: Set<NoteName> = []
        var current = model.task(named: name)
        while let owner = current, seen.insert(owner.name.noteName).inserted {
            if !owner.isDone(on: today) { return true }
            current = owner.projects.first.flatMap(model.task(named:))
        }
        return false
    }

    private static func key(_ status: TaskStatus) -> String { String(describing: status) }

    /// A level's rows in their new order.
    private func moved(_ new: [ListSection<ListedRow>]) {
        orderCommit.submit(new) { landed in
            if listID == "done" { await commitFiled(landed, nesting: nil) }
            else { await commitOpen(landed) }
        }
    }

    private func commitOpen(_ new: [ListSection<ListedRow>]) async {
        let old = sections(model.listContents(listID, query: ""))
        for section in new {
            let order = section.items.map(\.item.id)
            guard old.first(where: { $0.id == section.id })?.items.map(\.item.id) != order else { continue }
            await model.reorderTasks(order)
        }
    }

    /// Carried into a family (over the right part under the row above), or out of one to the top level where it was let go.
    private func nested(_ id: String, _ nest: ListNest<String>) {
        let landed = orderCommit.takeForNesting() ?? sections(model.listContents(listID, query: ""))
        if listID == "done" {
            let items = landed.flatMap(\.items)
            guard let entry = items.first(where: { $0.id == id })?.filed?.id else { return }
            let parent = nest.parent.flatMap { target in items.first(where: { $0.id == target })?.filed?.id }
            Task { await commitFiled(landed, nesting: .init(entry: entry, parent: parent, index: nest.index)) }
            return
        }
        guard let name = ListedRow.name(of: id) else { return }
        Task {
            if let parent = nest.parent {
                guard let parent = ListedRow.name(of: parent) else { return }
                await model.nest(name, under: parent, index: nest.index)
            } else {
                await model.unnest(name, order: nest.rows.compactMap(ListedRow.name(of:)))
            }
        }
    }

    private func commitFiled(_ sections: [ListSection<ListedRow>], nesting: FiledNesting?) async {
        let days = sections.compactMap { section -> FiledDayOrder? in
            guard section.id.hasPrefix(Self.filedPrefix) else { return nil }
            return FiledDayOrder(day: LocalDate(isoString: String(section.id.dropFirst(Self.filedPrefix.count))),
                                 entries: section.items.compactMap { $0.filed?.id })
        }
        await model.arrangeFiled(days, nesting: nesting)
    }

    private var traits: ListTraits<ListedRow> {
        var traits = ListTraits<ListedRow>()
        traits.depth = { $0.item.depth }
        // A high-priority task's soft red over its row, as in the pool.
        traits.fill = { [tokens] in tokens.plateTint(for: $0.item.task).map(ThemeColor.init) }
        traits.canNest = { [model] child, parent in
            if child.filed != nil { return parent.filed != nil && child.id != parent.id }
            return model.canNest(child.item.id, order: [parent.item.id, child.item.id])
        }
        return traits
    }

    /// The pool's menu for a task (Not today has no place outside Today); a filed one's own.
    private func menu(_ row: ListedRow) -> [ListAction] {
        if let filed = row.filed {
            return EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { action, _ in handler.handle(action, filed: filed) }
                .menu(.filedTask, for: row.item, isToday: false, excluding: [.openInObsidian])
        }
        let task = row.item.task
        let following: [ActionID: ListAction] = offersStatusMoves ? [.done: moveToAction(for: task)] : [:]
        return engine.menu(listID == "done" ? .filedTask : .context(of: task), for: row.item,
                           isToday: false, excluding: listID == "done" ? [.start, .openInObsidian] : [.start], following: following)
    }

    private var offersStatusMoves: Bool {
        guard let filter = model.config.lists.list(listID)?.filter, filter.feel == nil,
              filter.statuses.count == 1, let status = filter.statuses.first else { return false }
        return TaskStatus.open.contains(status)
    }

    private func moveToAction(for task: TaskItem) -> ListAction {
        let choices = StatusMenuChoices(model: model, tokens: tokens, icons: icons, scale: displayScale)
        return ListAction(title: L10n.string("action.moveTo"), icon: .symbol("arrow.turn.up.right"), child: {
            let actions = choices.actions(current: task.status) { status in
                guard status != task.status else { return }
                Task { await model.setStatus(status, of: task.name) }
            }
            return .init(actions: actions, selectionMode: .single)
        }) {}
    }

    private func swipes(_ row: ListedRow) -> ListSwipes {
        if let filed = row.filed {
            return EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { action, _ in handler.handle(action, filed: filed) }
                .swipes(.task, for: row.item, isToday: false)
        }
        return engine.swipes(.listTask, for: row.item, isToday: false)
    }

    /// As the pool's row: the name with its chips, the started icon before it, the parent over it when the parent is not in
    /// the list, and the completion date for a filed task.
    @ViewBuilder private func row(_ row: ListedRow) -> some View {
        let task = row.item.task
        if listID == "done" {
            ListRowContent(title: task.name, chips: chips(row.item), overline: row.item.project)
        } else {
            let started = task.isStarted
            ListRowContent(title: task.name, chips: chips(row.item),
                           icon: started ? .app(icons[.started]) : nil, iconColor: started ? ThemeColor(tokens.uiColor(.systemBlue)) : nil, iconGap: ListTheme.taskIconGap(started: started),
                           overline: row.item.project)
        }
    }

    /// The row's chips, in the pool's order.
    private func chips(_ item: DayItem) -> [ListChip] {
        RowChip.listChips(for: item, order: chipOrder, context: model.context(), icons: icons, tokens: tokens)
    }

    /// The "+" let go: under the row above (over the right part), or at its spot of its level.
    private func newItemDropped(_ drop: ListDrop, contents: TaskListContents) {
        let level = contents.groups.first { Self.key($0.status) == drop.sectionID }?.status ?? .thisWeek
        let rows = sections(contents).first { $0.id == drop.sectionID }?.items.map(\.item.id) ?? []
        let placement: NewItemPlacement
        if let parent = drop.parentRow, rows.indices.contains(parent) {
            placement = .subtask(of: rows[parent], index: drop.indexInParent, day: model.context().today)
        } else {
            var order = rows
            order.insert(TaskDragState.newItemGap, at: min(drop.row, order.count))
            placement = .list(level: TaskStatus.open.contains(level) ? level : .thisWeek, order: order)
        }
        router.openNewItem(NewItemSeed(kind: .task, placement: placement))
    }

    private var engine: EngineActions {
        EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { handler.handle($0, taskName: $1) }
    }

    private var handler: TaskActionHandler {
        TaskActionHandler(model: model, router: router, openURL: openURL) { pendingAction = $0 }
    }
}

/// A row of a Lists page list: a task, or a filed one (a done task may share an open one's name, so its id is its own).
struct ListedRow: Identifiable, Hashable {
    let item: DayItem
    var filed: TaskItem?

    var id: String { filed == nil ? item.id : "filed:" + String(describing: item.task.id) }

    /// The task's name behind a row's id (a filed row has none to nest).
    static func name(of id: String) -> String? {
        id.hasPrefix("filed:") ? nil : id
    }
}

/// A row's frame on the screen, told as it changes.
struct RowTracking: ViewModifier {
    let onChange: (CGRect) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onChange($0) }
    }
}
