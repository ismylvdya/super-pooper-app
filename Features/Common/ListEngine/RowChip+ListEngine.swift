import ListEngineChumbulev
import SwiftUI

extension RowChip {
    static func listChips(for item: DayItem, order: [RowChipKind], context: DayContext, icons: IconSet, tokens: DesignTokens) -> [ListChip] {
        listChips(chips(for: item, order: order, context: context), icons: icons, tokens: tokens)
    }

    static func listChips(_ chips: [RowChip], icons: IconSet, tokens: DesignTokens) -> [ListChip] {
        chips.map { chip in
            ListChip(kind: chip.id, content: .icon(.app(icons[chip.look.icon])),
                     color: ThemeColor(UIColor(tokens.color(of: chip.look))))
        }
    }
}
