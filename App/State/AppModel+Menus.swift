import Foundation

/// An action a menu shows, as `actions.json` describes it, whether it is the mark the item already has (shown, but
/// not selectable), and whether it is one of the rarer ones under the divider.
struct MenuEntry: Equatable {
    let action: ActionDefinition
    let isCurrent: Bool
    var isMore = false
    var group = 0
}

extension AppModel {
    /// The actions a menu offers for `item` now, in the menu's order (`ActionAvailability`): by the item's state, the day
    /// (Skip today and Not today only on today's page) and what the task store can do. `poolDay`: the row stands in that
    /// day's pool; today's offers Unworm.
    func menuEntries(_ menu: ActionMenu, for item: DayItem?, isToday: Bool = true,
                     poolDay: LocalDate? = nil, shownDay: LocalDate? = nil) -> [MenuEntry] {
        let definition = config.actions.menus[menu]
        let today = context().today
        let availability = ActionAvailability(capabilities: parts.capabilities, isToday: isToday,
                                              worms: poolDay == today ? sections(on: today).worms : [])
        var ids = menu == .habitQuantityContext && (shownDay ?? poolDay ?? today) > today
            ? definition.actions.filter { !$0.setsHabitMark && $0 != .setAmount }
            : definition.actions
        if (menu == .taskPage || menu == .habitPage), item?.task.isArchived == true {
            ids.removeAll { $0.setsHabitMark || $0 == .start }
        }
        if menu == .habitPage, item?.task.isTwiceADay != true { ids.removeAll { $0 == .twice } }
        let entries: [ActionAvailability.Entry]
        if menu == .habitsRow, let item {
            entries = availability.habitRowEntries(ids, for: item)
        } else {
            entries = availability.entries(ids, for: item, allowsQuantityCompletion: menu == .habitPage)
        }
        return entries.map { entry in
            MenuEntry(action: config.actions.definition(entry.action), isCurrent: entry.isCurrent, isMore: definition.more.contains(entry.action),
                      group: definition.groups.firstIndex(where: { group in group.contains(entry.action) }) ?? 0)
        }
    }

    /// The available left-swipe actions for this row.
    func leftSwipeActions(_ swipes: ActionSwipes, for item: DayItem?, isToday: Bool = true) -> [ActionDefinition] {
        let availability = ActionAvailability(capabilities: parts.capabilities, isToday: isToday)
        return availability.swipe(config.actions.swipes[swipes].trailing, for: item).map(config.actions.definition)
    }
}
