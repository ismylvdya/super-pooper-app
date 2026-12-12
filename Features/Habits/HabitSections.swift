import SwiftUI

/// The sections of a habit or repeatable task page (also used by the new-habit draft, which has no history yet): history,
/// subtasks, text and reminders; when it repeats; how it stands in the pool; the rest; statistics at the very bottom. History
/// and statistics are a habit's: a task that simply repeats has none unless the settings ask for them.
struct HabitSections: View {
    @Environment(AppModel.self) private var model
    let editor: TaskEditor
    var finishDescription: () -> Void = {}

    var body: some View {
        let showsHistory = !editor.isDraft && model.settings.habits.showsHistory(of: editor.task)
        if showsHistory { HabitHistorySection(habit: editor.task) }
        ParentTaskSection(editor: editor)
        // Its subtasks are tasks: they stand under its line and go along to its next day.
        SubtasksSection(editor: editor, header: "habitPage.subtasks")
        if let draft = editor.draft {
            DraftNoteSection(draft: draft, header: "habitPage.description", finish: finishDescription)
        } else {
            TaskNoteSection(taskName: editor.task.name, header: "habitPage.description", onEdit: editor.didEdit)
        }
        HabitRemindersSection(editor: editor)
        RecurrenceEditorSection(editor: editor)
        HabitDaySection(editor: editor)
        if !editor.task.habit.repeatable { HabitOptionsSection(editor: editor) }
        if !editor.isDraft {
            Plate {
                PlateRow(icon: .habit, title: "newItem.kind") {
                    NoteKindPicker(kinds: [.repeatable, .habit], selection: Binding(
                        get: { editor.task.kind },
                        set: { kind in editor.apply([.repeatable(kind == .repeatable)]) }), compact: true)
                }
            }
        }
        if showsHistory { HabitStatsSection(habit: editor.task) }
    }
}
