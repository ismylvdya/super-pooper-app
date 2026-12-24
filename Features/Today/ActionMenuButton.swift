import MenuEngineChumbulev
import SwiftUI

struct ActionMenuButton: View {
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens
    @Environment(\.actions) private var registry
    @Environment(\.icons) private var icons
    let menu: ActionMenu
    var item: DayItem?
    var accessibilityID = "more"
    var searchScope = SearchScope.tasks
    var onQuantityCommit: ((HabitQuantityDraft) -> Void)?
    let perform: (ActionDefinition) -> Void

    var body: some View {
        PageMoreMenu(search: { router.open(.search(searchScope)) }, accessibilityID: accessibilityID, includeHistory: false, extra: {
            let entries = model.menuEntries(menu, for: item)
            let groups = registry.menus[menu].groups.isEmpty
                ? [entries.filter { !$0.isMore }, entries.filter(\.isMore)]
                : Dictionary(grouping: entries, by: \.group).sorted { $0.key < $1.key }.map(\.value)
            return groups.map { group in
                group.map { entry in
                    let action = entry.action
                    let mark = registry.menus[menu].habitMarks ? HabitMarkIcon.icon(for: action.id) : nil
                    return MenuAction(title: L10n.string(action.title), icon: AppMenuStyle.icon(mark.map { icons[$0] } ?? action.icon),
                                      iconHeight: AppMenuStyle.iconHeight(for: action.id, tokens: tokens),
                                      tint: AppMenuStyle.tint(action, tokens: tokens), isEnabled: !entry.isCurrent,
                                      accessibilityID: "action.\(action.id.rawValue)", child: quantityMenu(for: action.id),
                                      run: { perform(action) })
                }
            }
        })
    }

    private func quantityMenu(for action: ActionID) -> (() -> MenuAction.Child)? {
        guard menu == .habitPage, action == .done, let habit = item?.task,
              let range = habit.habit.quantityTracking else { return nil }
        return {
            HabitQuantityPicker.menu(habit: habit, day: model.context().today, range: range,
                                     model: model, onCommit: onQuantityCommit)
        }
    }
}
