import SwiftUI

/// What the chips and the date sheet do not set: a task's status, how it feels, and Show as project.
struct TaskPropertiesSection: View {
    @Environment(AppModel.self) private var model
    let editor: TaskEditor

    private var task: TaskItem { editor.task }

    var body: some View {
        PlateSection(header: "taskPage.properties", info: "info.taskPage.properties") {
            statusRow
            FeelPicker(editor: editor)
            ShowAsProjectRow(editor: editor)
        }
    }

    /// The row shows the status's name alone, the menu each with its icon. An archived task's status has its own action in the "…"
    /// menu, and no place here.
    private var statusRow: some View {
        PlateRow(icon: .status, title: "taskPage.status", info: "info.taskPage.status") {
            Menu {
                StatusChoiceMenu(levels: TaskStatus.known, current: task.status,
                                 onPick: { editor.setStatus($0, today: model.context().today) })
            } label: {
                AlarmSoundValue(shown: StatusText.title(task.status))
            }
            .accessibilityIdentifier("taskPage.status")
        }
    }

}

/// A list in the picker, with its icon (`TaskListIcons`).
