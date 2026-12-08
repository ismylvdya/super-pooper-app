import ListEngineChumbulev
import SwiftUI

extension RowChip {
    static func listChips(for item: DayItem, order: [RowChipKind], icons: IconSet, tokens: DesignTokens) -> [ListChip] {
        chips(for: item, order: order).map { chip in
            ListChip(kind: chip.id, content: .icon(.app(icons[chip.look.icon])),
                     color: ThemeColor(UIColor(tokens.color(of: chip.look, onFill: item.task.isHighPriority))))
        }
    }
}
