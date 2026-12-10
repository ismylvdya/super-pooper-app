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
        // At the top of a habit's or repeatable task's own page; a new note picks its kind in the new page's slider.
        if !editor.isDraft {
            NoteKindPicker(kinds: [.repeatable, .habit], selection: Binding(
                get: { editor.task.kind },
                set: { kind in editor.apply([.repeatable(kind == .repeatable)]) }))
        }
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
        HabitDaySection(editor: editor)
        HabitOptionsSection(editor: editor)
        if showsHistory { HabitStatsSection(habit: editor.task) }
    }
}
