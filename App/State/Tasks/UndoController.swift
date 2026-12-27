import Foundation

/// Undo (.27143): an action from a menu or a swipe that can be taken back happens at once, and the banner offers Undo
/// for a few seconds instead of asking first. A step remembers, as they were, the notes the action may change — the note,
/// the subtasks that go along with it — and what was
/// decided about today. Taking it back puts all of that back: notes out of the trash or the done folder, their fields,
/// today's decisions. Only the latest step can be taken back, from the banner or the bar's "…"; a step taken back can
/// be done again from the "…" (Redo), which runs its action on the same notes anew.
@MainActor
@Observable
final class UndoController {
    struct Step: Equatable {
        let id = UUID()
        let action: ActionID
        /// The notes the action was taken on (several in Select mode).
        let names: [String]
        /// The notes as they were before the action.
        let notes: [TaskItem]
        /// The subtasks that go along with the note.
        let along: [String]
        let day: DayState
        /// The days' pool sections (a delete takes the notes out of them).
        let sections: [DaySections]
        /// Where the deleted notes lie in the trash.
        var trashed: [TrashedNote] = []
        /// A task of the done folder deleted from the Done list: taken back, it lies there again as it was.
        var filed: TaskItem?
    }

    private let tasks: TaskState
    private let writer: NoteWriter
    private let store: TaskStore
    private let trash: TaskTrash?
    private let deleteUndoMinutes: Double
    private let day: DayStateController
    private let sections: DaySectionsController
    private let derived: DerivedStatePublisher
    private let appEvents: AppEventSink
    private(set) var last: Step?
    private var pendingDelete: Step?
    var availableStep: Step? { last ?? pendingDelete }
    /// The step taken back last, for Redo; a new step forgets it.
    private(set) var undone: Step?

    init(tasks: TaskState, writer: NoteWriter, store: TaskStore, trash: TaskTrash?, day: DayStateController,
         sections: DaySectionsController, derived: DerivedStatePublisher, appEvents: AppEventSink, deleteUndoMinutes: Double = 30) {
        self.tasks = tasks
        self.writer = writer
        self.store = store
        self.trash = trash
        self.deleteUndoMinutes = deleteUndoMinutes
        self.day = day
        self.sections = sections
        self.derived = derived
        self.appEvents = appEvents
    }

    /// The action can be taken back here (`actions.json` → `undo`): a delete only where the store has a trash.
    func canUndo(_ action: ActionDefinition) -> Bool {
        switch action.undo {
        case .edits: true
        case .trash: trash != nil
        case nil: false
        }
    }

    /// What the action on the note may change, as it is before the action runs.
    func begin(_ action: ActionID, on name: String) -> Step? { begin(action, on: [name]) }

    /// What the action on the notes (Select mode) may change, as they are before it runs: one step for all of them.
    func begin(_ action: ActionID, on names: [String]) -> Step? {
        let chosen = names.compactMap(tasks.task(named:))
        guard !chosen.isEmpty else { return nil }
        let along = chosen.flatMap { note in
            guard action == .done || action == .twice || action.subtaskChange != nil else { return [TaskItem]() }
            return SubtaskCascade.subtasks(of: note, in: tasks.tasks, change: .deletion)
        }
        let going = Self.unique(chosen + along)
        let chosenIDs = Set(chosen.map(\.id))
        return Step(action: action, names: chosen.map(\.name), notes: Self.unique(going),
                    along: Self.unique(along).filter { !chosenIDs.contains($0.id) }.map(\.name), day: day.dayState,
                    sections: sections.storedSnapshots())
    }

    /// What a delete of a task of the done folder changes: only that file, which goes to the trash.
    func begin(_ action: ActionID, onFiled task: TaskItem) -> Step {
        Step(action: action, names: [task.name], notes: [], along: [], day: day.dayState, sections: sections.storedSnapshots(), filed: task)
    }

    /// The action has run: when it changed anything, the banner offers to take it back.
    func offer(_ step: Step, trashed: [TrashedNote]) {
        var step = step
        if store is PositionedTaskWriting, step.action == .delete, let note = trashed.last {
            if trashed.count > 1, let task = note.task {
                step = Step(action: .delete, names: [note.name], notes: [task], along: [], day: step.day, sections: step.sections)
            }
            step.trashed = [note]
            keepDeleteStep(step, note: note)
        } else {
            step.trashed = trashed
        }
        guard trashed.count > 0 || day.dayState != step.day || step.notes.contains(where: { tasks.task(named: $0.name) != $0 })
        else { return }
        last = step
        undone = nil
        appEvents.send(.undoable(UndoOffer(id: step.id, action: step.action, names: step.names, along: step.along)))
    }

    /// Puts back what the step's action changed; a step that is no longer the latest is left alone.
    func undo(_ id: UUID) async {
        guard let step = [last, pendingDelete].compactMap({ $0 }).first(where: { $0.id == id }) else { return }
        if last?.id == id { last = nil }
        if pendingDelete?.id == id { pendingDelete = nil }
        undone = step
        do {
            try await bringBack(step)
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return
        }
        for before in step.notes {
            guard let now = tasks.task(named: before.name) else { continue }
            await writer.write(now, TaskRestoring.edits(restoring: before, from: now))
        }
        day.restore(step.day)
        sections.restore(step.sections)
        await derived.publish()
    }

    func recoverPendingDelete() async {
        guard store is PositionedTaskWriting, pendingDelete == nil, let trash,
              let notes = try? await trash.notes(), let note = notes.last else { return }
        var step = Step(action: .delete, names: [note.name], notes: [], along: [], day: day.dayState,
                        sections: sections.storedSnapshots())
        step.trashed = [note]
        keepDeleteStep(step, note: note)
    }

    private func keepDeleteStep(_ step: Step, note: TrashedNote) {
        pendingDelete = step
        let remaining = (note.trashedAt ?? day.clock.now).addingTimeInterval(deleteUndoMinutes * 60)
            .timeIntervalSince(day.clock.now)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, remaining)))
            guard let self, self.pendingDelete?.id == step.id else { return }
            self.pendingDelete = nil
            if self.last?.id == step.id { self.last = nil }
        }
    }

    /// The step to do again, forgotten as it is taken: running it makes a new step.
    func takeRedo() -> Step? {
        defer { undone = nil }
        return undone
    }

    private static func unique(_ notes: [TaskItem]) -> [TaskItem] {
        var result: [TaskItem] = []
        for note in notes where !result.contains(where: { $0.id == note.id }) { result.append(note) }
        return result
    }

    /// The deleted notes out of the trash (a filed one back into the done folder), the tasks filed as done back among the
    /// active ones.
    private func bringBack(_ step: Step) async throws {
        if let trash, !step.trashed.isEmpty {
            for note in step.trashed { _ = try await trash.restore(note) }
            await tasks.reload(from: store)
            // The trash puts a note back among the tasks; a done one goes on into the done folder, where it was.
            if step.filed != nil { await writer.fileAwayDoneTasks() }
            if step.filed != nil || step.trashed.contains(where: { $0.task?.status == .done }),
               let rows = try? await store.filedTasks() {
                tasks.setFiled(rows)
            }
        }
        for before in step.notes where tasks.task(named: before.name) == nil {
            guard let filed = writer.filed(from: before.id) else { continue }
            let back = try await store.unfile(filed)
            tasks.removeFiled(filed)
            tasks.written(back)
            await tasks.reload(from: store)
            if let rows = try? await store.filedTasks() { tasks.setFiled(rows) }
        }
    }
}

/// The banner's offer to take an action back.
struct UndoOffer: Equatable, Sendable {
    let id: UUID
    let action: ActionID
    /// The notes the action was taken on (several in Select mode).
    let names: [String]
    /// The subtasks that went along with them.
    var along: [String] = []

    init(id: UUID, action: ActionID, names: [String], along: [String] = []) {
        self.id = id
        self.action = action
        self.names = names
        self.along = along
    }

    init(id: UUID, action: ActionID, name: String, along: [String] = []) {
        self.init(id: id, action: action, names: [name], along: along)
    }

    var name: String { names.first ?? "" }
}
