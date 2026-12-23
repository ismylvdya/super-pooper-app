import MenuEngineChumbulev
import SwiftUI

@MainActor
struct StatusMenuChoices {
    let model: AppModel
    let tokens: DesignTokens
    let icons: IconSet
    let scale: CGFloat

    func actions(current: TaskStatus, onPick: @escaping (TaskStatus) -> Void) -> [MenuAction] {
        let list = TaskListIcons(icons: icons, typed: model.settings.lists.symbols)
        let body = UIFont.preferredFont(forTextStyle: .body)
        return TaskStatus.open.map { status in
            let symbol = list.symbol(of: status)
            let icon = TabIconImage.glyph(symbol, font: body, others: list.symbols(besides: status),
                                          fit: tokens.bar(.tabGlyphFit), scale: scale) ?? UIImage(systemName: symbol)
            return MenuAction(title: StatusText.title(status), icon: icon, selection: { current == status },
                              run: { onPick(status) })
        }
    }
}
