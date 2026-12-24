import ListEngineChumbulev
import SwiftUI

/// The action registry (`actions.json`) as the list engine's menus and swipes: the same actions a row offers now
/// (`AppModel.menuEntries`, `leftSwipeActions`), with their titles, icons, colors and haptics, run the way the app runs
/// them (`perform`: its confirmation first, where the action asks for one).
@MainActor
struct EngineActions {
    let model: AppModel
    let tokens: DesignTokens
    let registry: ActionRegistry
    let icons: IconSet
    /// Runs an action on the task or habit of that name.
    let perform: (ActionDefinition, String) -> Void

    /// A row's menu: the frequent actions, then the rarer ones after a divider; what the row already is, greyed.
    func menu(_ menu: ActionMenu, for item: DayItem, isToday: Bool = true,
              poolDay: LocalDate? = nil, shownDay: LocalDate? = nil,
              excluding: Set<ActionID> = [], following: [ActionID: ListAction] = [:]) -> [ListAction] {
        let entries = model.menuEntries(menu, for: item, isToday: isToday, poolDay: poolDay, shownDay: shownDay)
            .filter { !excluding.contains($0.action.id) }
        let day = shownDay ?? poolDay ?? model.context().today
        let frequent = entries.filter { !$0.isMore }
        let more = entries.filter(\.isMore)
        let marks = registry.menus[menu].habitMarks
        return (frequent + more).enumerated().flatMap { index, entry -> [ListAction] in
            let action = entry.action
            let mark = marks ? HabitMarkIcon.icon(for: action.id) : nil
            let name = mark.map { icons[$0] } ?? action.icon
            let icon = ListIcon.app(name)
            let opacity = mark == .habitMarkOpen && menu != .habitsRow ? tokens.opacity(.habitOpenRing) : 1
            let child: (() -> ListAction.Child)?
            let opensQuantity = action.id == .setAmount || (menu == .habitsRow && action.id == .done)
            if opensQuantity, let range = item.task.habit.quantityTracking {
                child = {
                    HabitQuantityPicker.menu(habit: item.task, day: day, range: range, model: model)
                }
            } else {
                child = nil
            }
            let row = ListAction(title: L10n.string(action.title), icon: icon, tone: tone(action),
                                 color: ThemeColor(AppMenuStyle.tint(action, tokens: tokens)),
                                 dividerBefore: index == frequent.count && !frequent.isEmpty, isEnabled: !entry.isCurrent,
                                 iconOpacity: opacity, iconHeight: AppMenuStyle.iconHeight(for: action.id, tokens: tokens), child: child) {
                perform(action, item.id)
            }
            if let next = following[action.id] { return [row, next] }
            return [row]
        }
    }

    /// The first available action runs on a full swipe to the left.
    func swipes(_ swipes: ActionSwipes, for item: DayItem, isToday: Bool = true,
                run: ((ActionDefinition) -> Void)? = nil) -> ListSwipes {
        let action = model.leftSwipeActions(swipes, for: item, isToday: isToday).first
        return ListSwipes(trailing: action.map { action in
            ListSwipe(title: L10n.string(action.title), icon: .app(action.icon), color: ThemeColor(tokens.uiColor(tint(of: action)))) {
                Haptics.play(action.haptic)
                if let run { run(action) } else { perform(action, item.id) }
            }
        })
    }

    private func tone(_ action: ActionDefinition) -> ListAction.Tone {
        if action.destructive { return .destructive }
        return action.color == nil ? .plain : .positive
    }

    private func tint(of action: ActionDefinition) -> ColorToken {
        action.swipeTint.flatMap(ColorToken.init(rawValue:)) ?? (action.destructive ? .destructive : .accent)
    }
}

extension View {
    /// The engine's theme for every list under this view.
    func appListTheme() -> some View {
        listTheme(.app)
            .environment(\.taskRowIndicators, { chips, icons, tokens in
                AnyView(ListIndicatorRow(chips: RowChip.listChips(chips, icons: icons, tokens: tokens),
                                         look: ListTheme.app.rows.chips))
            })
    }
}

extension ListFeatures {
    static let filedNotes: ListFeatures = [.menu, .swipes, .haptics, .dim, .scrollIndicator, .wrapTitles]
}
