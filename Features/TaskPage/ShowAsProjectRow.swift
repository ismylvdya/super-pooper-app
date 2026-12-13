import SwiftUI

/// Shows the task under Projects in Lists and keeps the task itself out of the pool.
struct ShowAsProjectRow: View {
    let editor: TaskEditor

    var body: some View {
        PlateRow(icon: .project, title: "taskPage.showsAsProject", info: "info.taskPage.showsAsProject") {
            SwitchToggle("taskPage.showsAsProject", isOn: Binding(get: { editor.task.showsAsProject },
                                                                 set: { editor.apply([.showsAsProject($0)]) }))
                .labelsHidden()
                .accessibilityIdentifier("taskPage.showsAsProject")
        }
    }
}
