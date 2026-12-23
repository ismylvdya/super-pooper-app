import MenuEngineChumbulev
import SwiftUI

/// What a "+" opens: one page for a new task, repeatable task or habit, with a Task / Repeatable task / Habit slider under
/// the name (`NoteKind`) when the "+" was tapped; dragged into the pool or onto the timeline it is a task's page, no slider. The usual page
/// of the shown kind follows, with an empty name and the cursor already in it; switching the kind keeps the typed name
/// and what was set for each kind (`NewItemPage`). Nothing is written while it is open; Return in the name and Back do the same:
/// the page closes and the note of the shown kind is created with everything set here, with its banner. Another tab only hides
/// the page: the draft waits for the user to come back.
/// A name a note cannot take is shown right in the title; Return does not save it, and Back waits until it is changed.
/// A date typed into a task's name is blue: a tap on it sets the date and takes the words out; untapped, it stays words.
struct NewItemScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.icons) private var icons
    @Environment(\.scenePhase) private var scenePhase
    let seed: NewItemSeed
    /// The tab whose stack shows the page.
    var tab: AppTab?
    @State private var focus = PageFieldFocus()
    @State private var page: NewItemPage?
    @State private var didCancel = false
    @State private var routeIndex: Int?

    var body: some View {
        let current = page ?? model.newItemPage(seed)
        let editor = TaskEditor.draft(Binding(get: { page?.draft ?? current.draft }, set: { page?.draft = $0 }))
        return PageScaffold(title: current.name.isEmpty ? L10n.string(Self.titleKey(current.kind)) : current.name,
                            titleView: AnyView(NewNoteNameField(placeholder: LocalizedStringKey(Self.titleKey(current.kind)),
                                                                name: Binding(get: { page?.name ?? "" }, set: { page?.name = $0 }),
                                                                problem: current.nameProblem(model.nameProblem(in:)),
                                                                focus: focus,
                                                                onReturn: saveOnReturn))) {
            // A "+" dropped in the pool or on the timeline makes a task: only a tapped "+" offers the kinds.
            if seed.placement == nil {
                NoteKindPicker(kinds: NoteKindPicker.order,
                               selection: Binding(get: { page?.noteKind ?? current.noteKind }, set: { page?.noteKind = $0 }))
            }
            switch current.kind {
            case .task: TaskSections(editor: editor, finishDescription: saveDescription)
            case .habit: HabitSections(editor: editor, finishDescription: saveDescription)
            }
            Text(current.kind == .task ? "task.new.hint" : "habits.new.hint")
                .secondaryText(.hint)
        }
        .searchOnTitleHold(usesUIKitRecognizer: false) { router.open(.search(.tasks)) }
        .background { FocusAfterAppearance(focus: focus).frame(width: 0, height: 0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PageMoreMenu(search: { router.open(.search(.tasks)) }, accessibilityID: "taskPage.more", includeHistory: false, extra: {
                    [[MenuAction(title: L10n.string("common.cancel"), icon: AppMenuStyle.icon(icons[.close]),
                                 accessibilityID: "taskPage.more.cancel", run: cancel)]]
                })
            }
        }
        .navigationBarBackButtonHidden(current.nameProblem(model.nameProblem(in:)) != nil)
        .onAppear {
            if routeIndex == nil { routeIndex = router.path.lastIndex(of: .newItem(seed)) }
            if page == nil { page = current }
        }
        .onDisappear(perform: leave)
        .onChange(of: scenePhase) { _, phase in if phase == .background { keep() } }
    }

    private static func titleKey(_ kind: NewItemSeed.Kind) -> String {
        switch kind {
        case .task: "task.new.title"
        case .habit: "habits.new"
        }
    }

    /// A name the note can take closes the page, as Back does; `leave` creates the note.
    private func saveOnReturn() {
        guard let page, page.savedOnReturn(rules: model.nameProblem(in:)) != nil else { return }
        dismiss()
    }

    private func saveDescription() {
        guard let page, page.creation(unnamed: L10n.string("note.unnamed"), rules: model.nameProblem(in:)) != nil else { return }
        dismiss()
    }

    /// The app left the screen (another app, the phone locked): the note is made now, and the page becomes its page, to
    /// go on with it. The system may close an app it does not show, and a draft only in memory would be gone.
    private func keep() {
        guard !didCancel, tab == nil || tab == router.tab, router.path.last == .newItem(seed), let page else { return }
        // Leaving the page later has nothing left to make twice.
        self.page = nil
        let stack = tab ?? router.tab
        Task {
            if let name = await model.keepNewItem(page, unnamed: L10n.string("note.unnamed")) {
                router.replace(.newItem(seed), with: .task(name), on: stack)
            } else {
                self.page = page
            }
        }
    }

    /// Another tab was chosen: the page is still in its stack, only hidden. Otherwise the page is left for good, and the
    /// draft goes once its note is created.
    private func leave() {
        if let tab, router.tab != tab { return }
        if let routeIndex, router.path.indices.contains(routeIndex), router.path[routeIndex] == .newItem(seed) { return }
        guard !didCancel, let page else { return }
        self.page = nil
        Task { await model.create(from: page, unnamed: L10n.string("note.unnamed")) }
    }

    private func cancel() {
        didCancel = true
        page = nil
        dismiss()
    }
}
