import ListEngineChumbulev
import SwiftUI

/// A backlog page left of the pool (Soon, Half year, Someday): the list's tasks for the day shown, a list of the list
/// engine on the pool's plates (look "pool"), with the pool's tap and long-press menu; no swipes. Carried, a row moves
/// within the page, over its right part under the row above, over its left part out of its family, onto another page to that list, into the pool or onto the
/// timeline (`TasksCarry`). The tab bar's "+" carried over the page opens its place (a subtask's over the right part);
/// let go, the new task's page opens for that spot of the list. Pulled down, it syncs.
struct BacklogPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.actions) private var registry
    @Environment(\.chipOrder) private var chipOrder
    @Environment(TasksCarry.self) private var carry: TasksCarry?
    let list: BacklogList
    let plan: DayPlan
    let handler: TaskActionHandler
    /// Space under the page that belongs to the home indicator (the list scrolls under it).
    let bottomInset: CGFloat
    /// The edges of the list that lie under a system bar.
    let barEdges: Edge.Set
    /// The screen's margins beside the page.
    let edgeInset: CGFloat
    @State private var orderCommit = ListOrderCommit<DayItem>()
    @State private var dropIn = ListDropIn()

    var body: some View {
        let rows = rows
        ReorderableList(sections: Binding(get: { [ListSection(id: list.id, title: "", items: rows)] }, set: moved), look: "pool",
                        actions: { engine.menu(.context(of: $0.task), for: $0, isToday: false, excluding: [.start]) }, traits: traits, onNest: nested,
                        dropIn: dropIn, onDropIn: newItemDropped, space: carry?.space, name: list.id,
                        features: .tasksPool.union(.nesting),
                        onTap: { handler.run(registry.definition(.open), taskName: $0.id) },
                        onRefresh: { await model.sync() }) { row($0) }
            .engineNewItem(dropIn, owner: "backlog.\(list.id)") { router.takesNewItemOnTasks }
            .overlay(alignment: .top) {
                if rows.isEmpty {
                    Text("lists.empty")
                        .secondaryText(.hint)
                        .frame(maxWidth: .infinity, minHeight: tokens.size(.poolCounter))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("backlog.\(list.id)")
    }

    /// The list's tasks, a subtask under its parent, as in the pool.
    private var rows: [DayItem] {
        Self.rows(list, plan: plan, model: model)
    }

    static func rows(_ list: BacklogList, plan: DayPlan, model: AppModel) -> [DayItem] {
        SubtaskNesting.nested(model.backlogTasks(list, plan: plan).map(DayItem.init(listed:)))
    }

    private func moved(_ new: [ListSection<DayItem>]) {
        let order = new.flatMap(\.items).map(\.id)
        guard order != rows.map(\.id) else { return }
        orderCommit.submit(new) { sections in await model.reorderTasks(sections.flatMap(\.items).map(\.id)) }
    }

    private func nested(_ name: String, _ nest: ListNest<String>) {
        _ = orderCommit.takeForNesting()
        Task {
            if let parent = nest.parent {
                await model.nest(name, under: parent, index: nest.index)
            } else {
                await model.unnest(name, order: nest.rows)
            }
        }
    }

    private var traits: ListTraits<DayItem> {
        var traits = ListTraits<DayItem>()
        traits.depth = \.depth
        traits.fill = { [tokens] in tokens.plateTint(for: $0.task).map(ThemeColor.init) }
        traits.canNest = { [model] child, parent in model.canNest(child.id, order: [parent.id, child.id]) }
        return traits
    }

    private func row(_ item: DayItem) -> ListRowContent {
        let started = item.task.isStarted
        return ListRowContent(title: item.task.name, chips: RowChip.listChips(for: item, order: chipOrder, context: model.context(), icons: icons, tokens: tokens), icon: started ? .app(icons[.started]) : nil, iconColor: started ? ThemeColor(tokens.uiColor(.systemBlue)) : nil, iconGap: ListTheme.taskIconGap(started: started), overline: item.project)
    }

    /// The "+" let go: under the row above (the right part), or at its spot of the list.
    private func newItemDropped(_ drop: ListDrop) {
        let rows = rows.map(\.id)
        let placement: NewItemPlacement
        if let parent = drop.parentRow, rows.indices.contains(parent) {
            placement = .subtask(of: rows[parent], index: drop.indexInParent, day: plan.today)
        } else {
            var order = rows
            order.insert(TaskDragState.newItemGap, at: min(drop.row, order.count))
            placement = .list(level: list.status, order: order)
        }
        router.openNewItem(NewItemSeed(kind: .task, placement: placement))
    }

    private var engine: EngineActions {
        EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { handler.handle($0, taskName: $1) }
    }
}
