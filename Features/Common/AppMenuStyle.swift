import MenuEngineChumbulev
import SwiftUI

@MainActor
enum AppMenuStyle {
    static func icon(_ name: String) -> UIImage? {
        UIImage(systemName: name) ?? TemplateGlyph.asset(name)
    }

    static func iconHeight(for action: ActionID, tokens: DesignTokens) -> CGFloat? {
        tokens.menuIconScale(for: action).map { MenuAppearance.Metrics().iconHeight * $0 }
    }

    static func tint(_ action: ActionDefinition, tokens: DesignTokens) -> UIColor {
        switch action.id {
        case .done, .start, .partial, .twice:
            tokens.uiColor(.systemBlue)
        case .delete, .notToday, .skipToday:
            tokens.uiColor(.destructive)
        default:
            action.destructive ? tokens.uiColor(.destructive) : action.color.flatMap(ColorToken.init(rawValue:)).map(tokens.uiColor) ?? .label
        }
    }

    static func sections(_ groups: [[MenuAction]]) -> [MenuAction] {
        groups.filter { !$0.isEmpty }.enumerated().flatMap { index, group in
            guard index > 0, let first = group.first else { return group }
            return [first.startingSection()] + group.dropFirst()
        }
    }
}
