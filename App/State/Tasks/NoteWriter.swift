import Foundation

/// Every edit of a task's or habit's fields goes through here. The edits of one note run one after another, and each
/// decides from the note as the edit before it left it: a second quick tap (a toggle, a habit mark) does not repeat the
/// first one's decision. After a verified write the app updates the tasks, widgets and notifications.
@MainActor
final class NoteWriter {
    private let tasks: TaskState
    private let store: TaskStore
    private let day: DayStateController
    private let derived: DerivedStatePublisher
    private let backups: BackupPolicy
    private let appEvents: AppEventSink
    private let filesDoneTasks: Bool
    private var pendingOrder: Task<Void, Never>?
    /// The edit of each note still running.
    private var pendingEdits: [String: Task<Bool, Never>] = [:]
    /// What filing made of each note, by its id before (Undo brings a task done a moment ago back).
    private var filedFrom: [TaskID: TaskItem] = [:]

    init(tasks: TaskState, store: TaskStore, day: DayStateController, derived: DerivedStatePublisher, backups: BackupPolicy,
         appEvents: AppEventSink, filesDoneTasks: Bool) {
        self.tasks = tasks
        self.store = store
        self.day = day
        self.derived = derived
        self.backups = backups
        self.appEvents = appEvents
        self.filesDoneTasks = filesDoneTasks
    }

    @discardableResult
    func edit(_ name: String, _ changes: @escaping (TaskItem) -> [TaskEdit]) async -> Bool {
        let edit = enqueueEdit(name, changes)
        let saved = await edit.value
        if pendingEdits[name] == edit { pendingEdits[name] = nil }
        return saved
    }

    /// The edit takes its place in the note's line at once and runs when the edits before it are done.
    @discardableResult
    func enqueueEdit(_ name: String, _ changes: @escaping (TaskItem) -> [TaskEdit]) -> Task<Bool, Never> {
        let previous = pendingEdits[name]
        let edit = Task { @MainActor in
            _ = await previous?.value
            guard let note = self.tasks.task(named: name) else { return false }
            return await self.write(note, changes(note))
        }
        pendingEdits[name] = edit
        return edit
    }

    /// Returns when the edits of the note asked for so far are written.
    func waitForEdits(of name: String) async {
        _ = await pendingEdits[name]?.value
    }

    @discardableResult
    func write(_ task: TaskItem, _ changes: [TaskEdit], order: [String] = [], publish: Bool = true) async -> Bool {
        guard !changes.isEmpty || !order.isEmpty else { return true }
        guard let written = await apply(changes, to: task, order: order) else { return false }
        if DoneFiling.isDue(written) { await fileAwayDoneTasks() }
        if publish { await derived.publish() }
        return true
    }

    @discardableResult
    private func apply(_ changes: [TaskEdit], to task: TaskItem, order: [String]) async -> TaskItem? {
        do {
            let result: TaskWriteResult
            if let positioned = store as? PositionedTaskWriting {
                result = try await positioned.apply(changes, to: task, order: order)
            } else {
                result = try await store.apply(changes, to: task)
            }
            tasks.written(result.orderedItems ?? ([result.task] + result.subtasks))
            if result.reloadFamily { await reloadFamilyState() }
            if let clashes = AppEvent.clashes(in: result, of: task.name) { appEvents.send(clashes) }
            return result.task
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return nil
        }
    }

    /// Lines in a new order (a list's rows dragged, the pool's order, D-180): shown at once, and the store's lines take the
    /// places they have between them. Items with no place of their own yet (a store without lines) take one in that order.
    func reorder(_ names: [String]) async {
        let previous = pendingOrder
        let reorder = Task { @MainActor in
            await previous?.value
            for name in names { await waitForEdits(of: name) }
            let items = names.compactMap(tasks.task(named:))
            guard !items.isEmpty else { return }
            do {
                if let ordering = store as? TaskOrdering {
                    let written = try await ordering.reorder(items.map(\.id))
                    tasks.written(written)
                } else {
                    for (place, item) in items.enumerated() {
                        var moved = item
                        moved.storeOrder = place
                        tasks.written(moved)
                    }
                }
                await derived.publish()
            } catch {
                appEvents.send(.failure(AppFailure(error)))
            }
        }
        pendingOrder = reorder
        await reorder.value
        if pendingOrder == reorder { pendingOrder = nil }
    }

    /// Changes decided on the day's view of `task` (`DayStateController.local`) go back into the note's own zone.
    @discardableResult
    func writeLocal(_ task: TaskItem, _ changes: [TaskEdit], order: [String] = [], publish: Bool = true) async -> Bool {
        await write(task, ZonedTimes.stored(changes, of: task, calendar: day.calendar), order: order, publish: publish)
    }

    /// A date picked on the day's view of a task (Soon): on the phone's clock, written in the note's own zone.
    func setLocalDue(_ due: TaskDue?, of name: String) async {
        await edit(name) { note in ZonedTimes.stored([.due(due)], of: note, calendar: self.day.calendar) }
    }

    /// The task filing made of the note that had this id, if it is still among the filed ones.
    func filed(from id: TaskID) -> TaskItem? {
        filedFrom[id].flatMap { tasks.filedTask($0.id) }
    }

    /// Done tasks are filed away by the store. Runs after every
    /// write that marks a task done and at every sync (a task done in Obsidian).
    func fileAwayDoneTasks() async {
        guard filesDoneTasks else { return }
        let roots = DoneFiling.due(tasks.tasks).filter { task in
            !task.projects.contains { tasks.task(named: $0) != nil }
        }
        for task in roots where tasks.task(named: task.name) != nil { await fileAway(task) }
    }

    private func reloadFamilyState() async {
        let before = tasks.tasks
        await tasks.reload(from: store)
        if let filed = try? await store.filedTasks() {
            let today = day.context().today
            for note in before where tasks.task(named: note.name) == nil {
                if let archived = filed.first(where: { $0.name.isSameNoteName(as: note.name) && $0.completedDate == today }) {
                    filedFrom[note.id] = archived
                }
            }
            tasks.setFiled(filed)
        }
    }

    private func fileAway(_ task: TaskItem) async {
        do {
            try await backups.backup([task], reason: "done")
            let filed = try await store.fileAway(task)
            filedFrom[task.id] = filed
            tasks.remove(task)
            tasks.addFiled(filed)
            await reloadFamilyState()
            await derived.publish()
        } catch {
            SyncLog.logger.error("filing \(task.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
