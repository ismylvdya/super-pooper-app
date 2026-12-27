import Foundation

/// Intents about tasks and habits: menu and notification actions, edits, marks, new notes, rename, delete, subtasks and
/// the text, the trash and versions in conflict.
extension AppModel {
    func task(named name: String) -> TaskItem? { parts.tasks.task(named: name) }

    /// A menu action on a note; `day`: a habit mark for that day (habit page, notifications), `nil` = today.
    @discardableResult
    func perform(_ action: ActionID, on name: String, day: LocalDate? = nil) async -> Bool {
        guard task(named: name) != nil else { return false }
        return await run(action, on: name, day: day, announcing: true) != nil
    }

    /// An action from a menu or a swipe: one that can be taken back happens at once and the banner offers Undo
    /// (`UndoController`); any other runs as `perform` does.
    @discardableResult
    func performOfferingUndo(_ action: ActionDefinition, on name: String) async -> Bool {
        guard parts.undo.canUndo(action), let step = parts.undo.begin(action.id, on: name) else {
            return await perform(action.id, on: name)
        }
        guard let trashed = await run(action.id, on: name, day: nil, announcing: false) else { return false }
        parts.undo.offer(step, trashed: trashed)
        return true
    }

    /// Select mode: the action on every selected note, and one Undo in the banner for all of them (`BatchEdits`).
    /// `day`: the shown day, for a habit's mark and Not today (nil = today).
    func performOfferingUndo(_ action: ActionDefinition, on names: [String], day: LocalDate?) async {
        let step = parts.undo.canUndo(action) ? parts.undo.begin(action.id, on: names) : nil
        var trashed: [TrashedNote] = []
        switch action.id {
        case .highPriority:
            let isHigh = BatchEdits.highPriority(for: names.compactMap(task(named:)))
            for name in names { await parts.writer.edit(name) { _ in [.highPriority(isHigh)] } }
        default:
            // A subtask may have gone along with its parent already.
            for name in names where task(named: name) != nil {
                trashed += await run(action.id, on: name, day: day, announcing: step == nil) ?? []
            }
        }
        if let step { parts.undo.offer(step, trashed: trashed) }
    }

    /// The action needs its confirmation first: it has one, and it cannot be taken back here.
    func needsConfirmation(_ action: ActionDefinition, kind: NoteKind = .task) -> Bool {
        action.needsConfirmation && (action.id == .delete && kind != .task || !parts.undo.canUndo(action))
    }

    /// The banner's Undo: what the latest action offering it changed goes back.
    func undo(_ id: UUID) async { await parts.undo.undo(id) }

    /// The bar's Undo and Redo ("…"): the latest action that can be taken back, and the one just taken back.
    var canUndo: Bool { parts.undo.availableStep != nil }
    var canRedo: Bool { parts.undo.undone != nil }

    func undoLast() async {
        guard let step = parts.undo.availableStep else { return }
        await parts.undo.undo(step.id)
    }

    func redoLast() async {
        guard canRedo, let step = parts.undo.takeRedo() else { return }
        let names = step.names.filter { task(named: $0) != nil }
        guard !names.isEmpty else { return }
        await performOfferingUndo(config.actions.definition(step.action), on: names, day: nil)
    }

    /// Runs the action; returns where deleted notes lie in the trash (none for other actions), nil when it failed.
    private func run(_ action: ActionID, on name: String, day: LocalDate?, announcing: Bool) async -> [TrashedNote]? {
        switch action {
        case .done, .partial, .twice, .unmark:
            return await parts.notes.markFromMenu(name, as: action.habitMark, on: day) ? [] : nil
        case .skipToday: await parts.dayCommands.skip(name, on: day)
        case .notToday: await parts.dayCommands.notToday(name, on: day)
        case .archive: return await parts.notes.archive(name, announcing: announcing) ? [] : nil
        case .restoreThisWeek: await parts.notes.setStatus(.thisWeek, of: name)
        case .returnToToday: await parts.dayCommands.returnToToday(name)
        case .notTomorrow: await parts.dayCommands.notTomorrow(name)
        case .outdent: await parts.dayCommands.outdent(name)
        // One tab right needs the list's rows: the list runs it (`indent(_:rows:)`).
        case .indent: break
        case .returnTomorrow: await parts.dayCommands.returnTomorrow(name)
        case .notStarted: await edit(name) { _ in [.started(false)] }
        case .start: return await edit(name) { _ in [.started(true)] } ? [] : nil
        case .restoreHalfYear: await parts.notes.setStatus(.halfYear, of: name)
        case .restoreHabit: await parts.notes.setStatus(.habit, of: name)
        case .restoreFromArchive: await parts.notes.restoreFromArchive(name)
        case .returnFromDone: await parts.notes.returnToSoon(name)
        case .delete: return await parts.notes.delete(name, announcing: announcing)
        case .highPriority: await parts.writer.edit(name) { [.highPriority(!$0.isHighPriority)] }
        // Opening is the screen's; the trash restores its own notes, the timeline deletes its events, a notification
        // snoozes or dismisses itself.
        case .open, .openInObsidian, .setAmount, .restoreFromTrash, .deleteEvent, .snooze, .dismissAlert: break
        case .unworm: unworm([name], on: day)
        // Worm and New section had picked tasks to act on (the pool's Select mode, gone): nothing to do on one.
        case .worm, .newSection: break
        }
        return []
    }

    /// An action on a task of the done folder (the Done list): its name may also be an active note's, so it goes by id.
    /// An action on a task of the done folder: a delete that the trash can take back happens at once and the banner
    /// offers Undo, which puts the task back into the done folder as it was.
    func performOfferingUndo(_ action: ActionDefinition, onFiled id: TaskID) async {
        guard action.id == .delete, parts.undo.canUndo(action), let task = parts.tasks.filedTask(id) else {
            await perform(action.id, onFiled: id)
            return
        }
        let step = parts.undo.begin(action.id, onFiled: task)
        guard let trashed = await parts.notes.deleteFiled(id, announcing: false) else { return }
        parts.undo.offer(step, trashed: trashed)
    }

    func perform(_ action: ActionID, onFiled id: TaskID) async {
        switch action {
        case .returnFromDone: await parts.notes.returnFiled(id)
        case .delete: await parts.notes.deleteFiled(id)
        default: break
        }
    }

    /// A button on a delivered notification, for the day the notification belongs to. Habits: the second Done of a day
    /// with two reminders is Twice. Tasks are simply done.
    func performNotificationAction(_ action: ActionID, on name: String, day: LocalDate?) async {
        guard let note = task(named: name) else { return }
        let today = context().today
        let day = day ?? today
        guard note.isHabit, let pressed = action.habitMark else {
            await perform(action, on: name, day: day == today ? nil : day)
            return
        }
        await parts.notes.markFromNotification(name, pressed: pressed, on: day)
    }

    /// Edits decided from the note as it is when they run (two quick taps go there and back).
    @discardableResult
    func edit(_ name: String, _ changes: @escaping (TaskItem) -> [TaskEdit]) async -> Bool {
        await parts.writer.edit(name, changes)
    }
    func update(_ name: String, _ changes: [TaskEdit]) async { await parts.writer.edit(name) { _ in changes } }

    /// A date picked on the day's view of a task (Soon): on the phone's clock, written in the note's own zone.
    func setLocalDue(_ due: TaskDue?, of name: String) async { await parts.writer.setLocalDue(due, of: name) }

    @discardableResult
    func setStatus(_ status: TaskStatus, of name: String) async -> Bool { await parts.notes.setStatus(status, of: name) }

    /// Tap on a habit's day: none → Done (→ Twice) → none.
    func cycleHabit(_ name: String, on day: LocalDate) async { await parts.notes.cycleHabit(name, on: day) }
    func setHabitMark(_ name: String, on day: LocalDate, to mark: HabitMark?) async {
        await parts.notes.setHabitMark(name, on: day, to: mark)
    }

    @discardableResult
    func setHabitQuantity(_ name: String, on day: LocalDate, to amount: Int?) async -> Bool {
        await parts.notes.setHabitQuantity(name, on: day, to: amount)
    }
    func moveHabits(_ names: [String]) { updateSettings { $0.habits.order = names } }

    func nameProblem(in name: String) -> NoteNameProblem? { parts.notes.nameProblem(in: name) }
    func newHabitDraft() -> NoteDraft { parts.notes.newHabitDraft() }
    func newItemPage(_ seed: NewItemSeed) -> NewItemPage { parts.notes.newItemPage(seed) }
    func newItemPage(kind: NewItemSeed.Kind) -> NewItemPage { newItemPage(NewItemSeed(kind: kind)) }
    /// A date typed into a name ("tomorrow 18:20"), by now's logical day.

    /// The new-item page is left; true once the page is done with (see `NoteCommands.create(from:unnamed:)`).
    func create(from page: NewItemPage, unnamed: String) async -> Bool { await parts.notes.create(from: page, unnamed: unnamed) }

    /// The app leaves the screen with a new note's page open: what was set there becomes the note at once, so nothing
    /// typed is lost if the system closes the app; the page goes on as the note's own. Nil when there was nothing to keep.
    func keepNewItem(_ page: NewItemPage, unnamed: String) async -> String? {
        await BackgroundTime.finish("newItem") { await self.parts.notes.createNote(from: page, unnamed: unnamed) }
    }

    /// The app leaves the screen: every text typed and not written yet is written now, not after the usual pause.
    func flushTexts() async { await parts.texts.flushAll() }
    func create(_ draft: NoteDraft, named name: String) async -> String? { await parts.notes.create(draft, named: name) }

    @discardableResult
    func rename(_ name: String, to newName: String, didWrite: (() -> Void)? = nil) async -> Bool {
        await parts.notes.rename(name, to: newName, didWrite: didWrite)
    }
    func externalURL(for name: String) async -> URL? { await parts.notes.externalURL(for: name) }

    func reorderTasks(_ names: [String]) async { await parts.notes.reorderTasks(names) }
    func addSubtask(_ name: String, to parent: String) async { await parts.notes.addSubtask(name, to: parent) }

    // MARK: - Text

    var successfulSyncs: Int { parts.sync.successfulSyncs }

    func setTitleSave(_ id: UUID, save: (() async -> Void)?) { parts.sync.setTitleSave(id, save: save) }
    func hasPendingBody(of name: String) -> Bool { parts.texts.hasPendingChanges(in: name) }

    func filedExternalURL(_ task: TaskItem) async -> URL? {
        await parts.services.links?.externalURL(for: task)
    }

    func arrangeFiled(_ days: [FiledDayOrder], nesting: FiledNesting?) async {
        guard let store = parts.services.tasks as? FiledTaskOrdering else { return }
        do {
            parts.tasks.setFiled(try await store.arrangeFiled(days, nesting: nesting))
        } catch {
            parts.appEvents.send(.failure(AppFailure(error)))
        }
    }

    func filedText(_ task: TaskItem) async throws -> String { try await parts.services.tasks.text(of: task) }

    func openBody(of name: String) async { await parts.texts.open(name) }
    func editBody(_ text: String, of name: String) { parts.texts.edit(text, of: name) }
    func closeBody(of name: String) { parts.texts.close(name) }
    @discardableResult
    func flushBody(of name: String) async -> Bool { await parts.texts.flush(name) }
    func finishBody(of name: String) async { await parts.texts.finish(name) }

    // MARK: - Trash and conflicts

    /// The store has a trash (otherwise deleting is for good and there is no trash screen).
    var hasTrash: Bool { parts.capabilities.hasTrash }
    var trashCount: Int? { trashedNotes.isEmpty ? nil : trashedNotes.count }
    func eraseTrash() async { await parts.trash.erase() }
    func refreshTrash() async { await parts.trash.refresh() }
    func trashedText(_ note: TrashedNote) async -> String { await parts.trash.text(of: note) }
    func restore(_ note: TrashedNote) async { await parts.trash.restore(note) }
    /// The note of that name in the trash, the latest put there (as the trash screen last read it).
    func trashedNote(named name: String) -> TrashedNote? { trashedNotes.first { $0.name.isSameNoteName(as: name) } }
    /// "Restore from trash" on the page of a note in the trash.
    func restoreFromTrash(named name: String) async {
        if let note = trashedNote(named: name) { await restore(note) }
    }
    func deletePermanently(_ note: TrashedNote) async { await parts.trash.deletePermanently(note) }

    func versions(of name: String) async throws -> [NoteVersion] { try await parts.conflicts.versions(of: name) }
    func resolveConflict(_ text: String, of name: String, basedOn versions: [NoteVersion]) async -> Bool {
        await parts.conflicts.resolve(text, of: name, basedOn: versions)
    }
}
