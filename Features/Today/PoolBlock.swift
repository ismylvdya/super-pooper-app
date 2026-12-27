import ListEngineChumbulev
import SwiftUI

/// Untimed tasks of the day, under the headers of the day's sections (Morning, Day, Evening and the user's own): a list of
/// the list engine (look "pool"). A tap opens a task, a long press its menu; no swipes. Carried, a row moves within the
/// pool (today) and into another section (another day: only into another section — its pool has no order of its own),
/// over the right part it becomes the subtask of the row above (today), over the left part it leaves its family, off the pool onto the timeline it gets the time
/// under the finger, onto a backlog page it goes to that list (`TasksCarry`). A block dragged from the timeline lands
/// here and loses its time. The habits of a routine stand joined on one plate; a long task's plate is taller. A section's
/// title is edited in place. The tab bar's "+" carried over the pool opens its place; let go, the new task's page opens
/// for that spot. Pulled down, it syncs.
struct PoolBlock: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.rules) private var rules
    @Environment(\.icons) private var icons
    @Environment(\.actions) private var registry
    @Environment(\.chipOrder) private var chipOrder
    @Environment(\.pageViewportMargins) private var pageViewportMargins
    @Environment(\.physicalBottom) private var physicalBottom
    @Environment(TasksCarry.self) private var carry: TasksCarry?
    @Environment(TaskDragState.self) private var drag: TaskDragState?
    let plan: DayPlan
    let handler: TaskActionHandler
    @State private var orderCommit = ListOrderCommit<DayItem>()
    @State private var dropIn = ListDropIn()

    var body: some View {
        ReorderableList(sections: Binding(get: { sections }, set: moved), look: "pool",
                        actions: { engine.menu(.context(of: $0.task), for: $0, isToday: plan.isToday, poolDay: plan.today, excluding: [.start]) },
                        onRename: { model.renameSection($0, to: $1, on: plan.today) }, traits: traits, onNest: nested,
                        dropIn: dropIn, onDropIn: newItemDropped, space: carry?.space, name: TasksCarry.pool, features: features,
                        onTap: { handler.run(registry.definition(.open), taskName: $0.id) },
                        onRefresh: { await model.sync() },
                        hidesTopScrollEdge: true,
                        horizontalViewportMargins: physicalBottom == nil ? pageViewportMargins : nil,
                        footer: isLaterDay && !plan.pool.isEmpty ? AnyView(hint("pool.laterDay")) : nil) { row($0) }
            .engineNewItem(dropIn, owner: Self.newItemOwner) {
                router.takesNewItemOnTasks
            }
            .onChange(of: drag?.newItemPoint) { _, point in
                if point != nil { drag?.turnAfterDwell(.block(.pool), seconds: rules.gestures.newItemTurnDwellSeconds) }
            }
            .overlay(alignment: .top) {
                if plan.pool.isEmpty {
                    hint(isLaterDay ? "pool.laterDay" : "pool.empty")
                }
            }
            .frame(idealWidth: tokens.size(.poolWidth))
    }

    private static let newItemOwner = "poolDrop"

    /// A day after today: its pool fills up only with its turn.
    private var isLaterDay: Bool { plan.today > model.context().today }

    private var features: ListFeatures { .tasksPool.union([.crossSection, .renameSections, .nesting, .topEdgeFade]) }

    private var pool: DayPoolRows {
        DayPoolRows(plan: plan, daySections: model.sections(on: plan.today), definitions: rules.pool.defaultSections)
    }

    private var sections: [ListSection<DayItem>] { pool.sections }

    private func moved(_ new: [ListSection<DayItem>]) {
        orderCommit.submit(new) { await pool.move($0, model: model, day: plan.today) }
    }

    /// Carried into a family, or out of one to the top level where it was let go.
    private func nested(_ name: String, _ nest: ListNest<String>) {
        let landed = orderCommit.takeForNesting()
        Task {
            if let parent = nest.parent {
                await model.nest(name, under: parent, index: nest.index)
            } else {
                let target = landed?.first { $0.items.contains(where: { $0.id == name }) }?.id
                await model.unnest(name, order: nest.rows, section: target, on: plan.today)
            }
        }
    }

    private var traits: ListTraits<DayItem> {
        var traits = ListTraits<DayItem>()
        traits.depth = \.depth
        // A high-priority task's soft red over its plate.
        traits.fill = { [tokens] in tokens.plateTint(for: $0.task).map(ThemeColor.init) }
        // The habits of a routine (wormed) share one plate.
        traits.joined = { $0.isHabit && $0.task.habit.timeOfDay != nil }
        traits.canNest = { [model] child, parent in model.canNest(child.id, order: [parent.id, child.id]) }
        return traits
    }

    /// The name with its chips, the started icon before it, the parent over it.
    private func row(_ item: DayItem) -> ListRowContent {
        let started = item.task.isStarted && !item.isDone
        return ListRowContent(title: item.task.name, chips: chips(item),
                              icon: started ? .app(icons[.started]) : nil, iconColor: started ? ThemeColor(tokens.uiColor(.systemBlue)) : nil, iconGap: ListTheme.taskIconGap(started: started),
                              overline: item.project)
    }

    private func chips(_ item: DayItem) -> [ListChip] {
        RowChip.listChips(for: item, order: chipOrder, context: model.context(), icons: icons, tokens: tokens)
    }

    /// The "+" let go: under the row above, or at its spot of its section.
    private func newItemDropped(_ drop: ListDrop) {
        let placement: NewItemPlacement
        if let parent = pool.parent(at: drop) {
            placement = .subtask(of: parent, index: drop.indexInParent, day: plan.today)
        } else {
            placement = .pool(order: pool.order(inserting: [TaskDragState.newItemGap], at: drop),
                              section: drop.sectionID, day: plan.today)
        }
        router.openNewItem(NewItemSeed(kind: .task, placement: placement))
    }

    private func hint(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .secondaryText(.hint)
            .frame(maxWidth: .infinity, minHeight: tokens.size(.poolCounter))
    }

    private var engine: EngineActions {
        EngineActions(model: model, tokens: tokens, registry: registry, icons: icons) { handler.handle($0, taskName: $1) }
    }
}

extension ListFeatures {
    static let tasksPool: ListFeatures = [.carry, .menu, .haptics, .autoscroll, .dim, .treeLines, .dropIn, .crossList]
}
