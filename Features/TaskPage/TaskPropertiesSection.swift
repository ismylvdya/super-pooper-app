import MenuEngineChumbulev
import SwiftUI

/// What the chips and the date sheet do not set: a task's status and how it feels.
struct TaskPropertiesSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.displayScale) private var displayScale
    let editor: TaskEditor

    private var task: TaskItem { editor.task }

    var body: some View {
        PlateSection(header: "taskPage.properties", info: "info.taskPage.properties") {
            statusRow
            FeelPicker(editor: editor)
        }
    }

    /// The row shows the status's name alone, the menu each with its icon. An archived task's status has its own action in the "…"
    /// menu, and no place here.
    private var statusRow: some View {
        PlateRow(icon: .status, title: "taskPage.status", info: "info.taskPage.status") {
            MenuBubbleButton(selectionMode: .single, actions: {
                StatusMenuChoices(model: model, tokens: tokens, icons: icons, scale: displayScale)
                    .actions(current: task.status) { editor.setStatus($0, today: model.context().today) }
            }) {
                AlarmSoundValue(shown: StatusText.title(task.status))
            }
            .accessibilityIdentifier("taskPage.status")
        }
    }

}
