import SwiftUI

/// The note's title is edited in place and submitted by Return, focus loss, or a vault sync.
struct HeaderNameField: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    let task: TaskItem
    let onReturn: () -> Void
    let onRenamed: (String) -> Void
    @State private var session = UUID()
    @State private var draft: String?
    @State private var savedName: String?
    @State private var routeName: String?
    @State private var isVisible = false
    @State private var isSubmitting = false
    @State private var saving: Task<Void, Never>?
    @FocusState private var isEditing: Bool

    var body: some View {
        TitleTextField(placeholder: task.isHabit ? "habitPage.name.placeholder" : "taskPage.name.field",
                       text: Binding(get: { draft ?? task.name }, set: edited),
                       color: task.isHabit ? tokens.habitNameColor(task) : tokens.color(.primaryText), isFocused: $isEditing,
                       onReturn: submit)
            .onSubmit(submit)
            .onChange(of: isEditing) { _, editing in
                if !editing, !isSubmitting { Task { await commit() } }
            }
            .onAppear {
                isVisible = true
                if let draft { edited(draft) }
            }
            .onDisappear {
                isVisible = false
                model.setTitleSave(session, save: nil)
                Task {
                    if let saving { await saving.value }
                    await commit()
                }
            }
    }

    private func submit() {
        guard !isSubmitting else { return }
        if let draft {
            let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, model.nameProblem(in: name) == nil else { return }
        }
        isSubmitting = true
        model.setTitleSave(session, save: nil)
        onReturn()
    }

    private func edited(_ value: String) {
        if routeName == nil { routeName = task.name }
        draft = value
        let dirty = value.trimmingCharacters(in: .whitespacesAndNewlines) != (savedName ?? task.name)
        model.setTitleSave(session, save: dirty ? { await commit() } : nil)
    }

    private func commit() async {
        if let saving { await saving.value; return }
        let name = savedName ?? task.name
        guard let draft else { return }
        let submitted = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitted.isEmpty, submitted != name else {
            self.draft = nil
            model.setTitleSave(session, save: nil)
            return
        }

        let write = Task { @MainActor in
            defer { saving = nil }
            await model.rename(name, to: submitted) {
                savedName = submitted
                if self.draft == draft { self.draft = nil }
                let stillDirty = self.draft.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) != submitted } ?? false
                onRenamed(submitted)
                if !stillDirty {
                    model.setTitleSave(session, save: nil)
                    if isVisible, router.path.last == .task(routeName ?? name) {
                        routeName = submitted
                        router.path[router.path.count - 1] = .task(submitted)
                    }
                }
            }
        }
        saving = write
        await write.value
    }
}
