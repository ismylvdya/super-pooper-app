import SwiftUI

/// How a habit stands in the pool: whether it is there at all and, if it is, its priority, routine and feel.
struct HabitDaySection: View {
    let editor: TaskEditor

    private var task: TaskItem { editor.task }

    var body: some View {
        PlateSection(header: "habitPage.day") {
            PlateRow(icon: .today, title: "habitPage.showInToday", info: "info.habitPage.showInToday") {
                SwitchToggle("habitPage.showInToday", isOn: Binding(get: { task.habit.showInToday }, set: { editor.apply([.showInToday($0)]) }))
                    .labelsHidden()
            }
            Group {
                PlateRow(icon: .high, title: "taskPage.high", info: "info.taskPage.high") {
                    SwitchToggle("taskPage.high", isOn: Binding(get: { task.isHighPriority }, set: { editor.apply([.highPriority($0)]) }))
                        .labelsHidden()
                        .accessibilityIdentifier("taskPage.high")
                }
                PlateRow(icon: .timeOfDay, title: "habitPage.timeOfDay", info: "info.habitPage.timeOfDay") {
                    PageChoiceMenu(title: "habitPage.timeOfDay",
                                   selection: Binding(get: { task.habit.timeOfDay }, set: { editor.apply([.timeOfDay($0)]) }),
                                   options: [nil] + HabitTimeOfDay.allCases.map(Optional.some)) { routine in
                        L10n.string("habitPage.timeOfDay." + (routine?.rawValue ?? "any"))
                    }
                }
                FeelPicker(editor: editor)
            }
            .disabled(!task.habit.showInToday)
        }
    }
}
