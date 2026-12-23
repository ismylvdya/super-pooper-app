import MenuEngineChumbulev
import SwiftUI

struct PageMoreMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.icons) private var icons
    let search: () -> Void
    var accessibilityID = "page.more"
    var includeHistory = true
    var includesSettings = false
    var extra: () -> [[MenuAction]] = { [] }
    var afterHistory: () -> [[MenuAction]] = { [] }

    var body: some View {
        MoreMenu(accessibilityID: accessibilityID) {
            var groups = [[MenuAction(title: L10n.string("search.title"), icon: AppMenuStyle.icon(icons[.search]),
                                      accessibilityID: "\(accessibilityID).search", run: search)]]
            groups += extra()
            if includeHistory {
                groups.append([
                    MenuAction(title: L10n.string("common.undo"), icon: AppMenuStyle.icon(icons[.undo]),
                               isEnabled: model.canUndo, accessibilityID: "\(accessibilityID).undo", run: {
                        Task { await model.undoLast() }
                    }),
                    MenuAction(title: L10n.string("common.redo"), icon: AppMenuStyle.icon(icons[.redo]),
                               isEnabled: model.canRedo, accessibilityID: "\(accessibilityID).redo", run: {
                        Task { await model.redoLast() }
                    }),
                ])
            }
            groups += afterHistory()
            if includesSettings {
                let symbol = model.tabBarSymbols.symbol(of: .settings, isSelected: false)
                groups.append([MenuAction(title: L10n.string("menu.appSettings"), icon: AppMenuStyle.icon(symbol),
                                          accessibilityID: "\(accessibilityID).settings", run: { router.show(.settings) })])
            }
            return AppMenuStyle.sections(groups)
        }
    }
}
