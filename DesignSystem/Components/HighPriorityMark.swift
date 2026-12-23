import SwiftUI

extension DesignTokens {
    var highPriorityFill: UIColor {
        let base = uiColor(.plateBackground)
        let red = (bundledPriorityTint ?? color[.high]).uiColor
        let amount = opacity(.toggleChipFill)
        return UIColor { traits in
            let background = Color(uiColor: base.resolvedColor(with: traits))
            let tint = Color(uiColor: red.resolvedColor(with: traits))
            return UIColor(background.mix(with: tint, by: amount))
        }
    }

    /// A high-priority task's plate is tinted soft red everywhere a task stands (pool, timeline, lists, the review,
    /// widgets); nil for any other task, whose plate keeps its own color (D-184).
    func plateTint(for task: TaskItem) -> Color? {
        task.isHighPriority ? Color(uiColor: highPriorityFill) : nil
    }
}
