import SwiftUI

/// The note body, edited as plain text; the model reads it and writes it shortly after typing stops. A text that could
/// not be read shows a problem instead of an empty field.
struct TaskNoteSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    let taskName: String
    var header: LocalizedStringKey = "taskPage.note"
    var onEdit: () -> Void = {}

    var body: some View {
        PlateSection(header: header, info: "info.taskPage.note", inset: .descriptionButtonInset) {
            if model.noteBody(taskName)?.state == .unavailable {
                Label("taskPage.note.unavailable", systemImage: icons[.problem])
                    .font(tokens.font(.hint))
                    .foregroundStyle(tokens.color(.problem))
                    .accessibilityIdentifier("taskPage.note.unavailable")
                    .padding(tokens.space(.plateInner) - tokens.space(.descriptionButtonInset))
            } else {
                // One line when empty, growing with the text.
                NoteTextField(text: text) {
                    Task { await model.finishBody(of: taskName) }
                }
                .disabled(model.noteBody(taskName)?.state != .editing)
            }
        }
        .task(id: taskName) { await model.openBody(of: taskName) }
        .onChange(of: taskName) { old, _ in model.closeBody(of: old) }
        .onDisappear { model.closeBody(of: taskName) }
    }

    private var text: Binding<String> {
        Binding(get: { model.noteBody(taskName)?.text ?? "" }, set: {
            guard $0 != model.noteBody(taskName)?.text else { return }
            onEdit()
            model.editBody($0, of: taskName)
        })
    }
}

/// The text of a task that is not created yet: kept in the draft and written with the note.
struct DraftNoteSection: View {
    @Binding var draft: NoteDraft
    var header: LocalizedStringKey = "taskPage.note"
    let finish: () -> Void

    var body: some View {
        PlateSection(header: header, info: "info.taskPage.note", inset: .descriptionButtonInset) {
            NoteTextField(text: $draft.body, finish: finish)
        }
    }
}
