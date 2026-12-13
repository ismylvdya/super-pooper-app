import SwiftUI

/// The sections of a habit or repeatable task page (also used by the new-habit draft, which has no history yet): history,
/// subtasks, text and reminders; when it repeats; how it stands in the pool; other properties and statistics. The kind
/// picker is the last row on an existing note. The history settings determine whether repeatable tasks show statistics.
struct HabitSections: View {
    @Environment(AppModel.self) private var model
    let editor: TaskEditor
    var finishDescription: () -> Void = {}

    var body: some View {
        let isRepeatable = editor.task.habit.repeatable
        let showsHistory = !editor.isDraft && model.settings.habits.showsHistory(of: editor.task)
        if showsHistory { HabitHistorySection(habit: editor.task) }
        ParentTaskSection(editor: editor)
        // Its subtasks are tasks: they stand under its line and go along to its next day.
        SubtasksSection(editor: editor, header: "habitPage.subtasks")
        if let draft = editor.draft {
            DraftNoteSection(draft: draft, header: "habitPage.description", finish: finishDescription)
        } else {
            TaskNoteSection(taskName: editor.task.name, header: "habitPage.description")
        }
        HabitRemindersSection(editor: editor)
        RecurrenceEditorSection(editor: editor)
        if showsHistory && isRepeatable { HabitStatsSection(habit: editor.task) }
        HabitDaySection(editor: editor)
        if !isRepeatable {
            HabitOptionsSection(editor: editor)
            if showsHistory { HabitStatsSection(habit: editor.task) }
        }
        if !editor.isDraft {
            Plate {
                PlateRow(icon: .habit, title: "newItem.kind") {
                    NoteKindPicker(kinds: [.repeatable, .habit], selection: Binding(
                        get: { editor.task.kind },
                        set: { kind in editor.apply([.repeatable(kind == .repeatable)]) }), compact: true)
                }
            }
        }
    }
}
