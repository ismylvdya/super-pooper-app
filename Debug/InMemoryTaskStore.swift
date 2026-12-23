#if DEBUG
import Foundation

/// Task notes in memory for previews and tests of the app state.
actor InMemoryTaskStore: TaskStore, TaskTrash, TaskOrdering, VersionConflictResolving, ExternalLinking, TaskBackups, FolderInspecting {
    /// Notes moved to the done folder.
    private var filed: [TaskItem] = []
    /// Notes moved to the trash, by where they lie there.
    private var trashed: [String: TaskItem] = [:]
    private var tasks: [TaskItem]
    private var bodies: [String: String] = [:]
    /// Texts that cannot be read (not downloaded, broken YAML), and every text written, in order.
    private var unreadableBodies: Set<String> = []
    private(set) var bodyWrites: [String] = []
    /// Scans throw this (tests of a vault that cannot be read).
    private var scanError: Error?
    /// Scans wait here after listing the notes until the test opens it (tests of work that overlaps a sync); how many ran.
    private var scanGate: AsyncGate?
    private(set) var scanCount = 0

    /// The names a note can take, as the TaskNotes store has them.
    private let names: ObsidianNoteNames

    /// Today, logically, and the day's boundary: an edit's date decides the pool, as in the file (`TodayPool.settled`).
    private let today: @Sendable () -> LocalDate?
    private let boundary: LocalTime

    init(tasks: [TaskItem], names: ObsidianNoteNames, today: @escaping @Sendable () -> LocalDate? = { nil }, boundary: LocalTime = .midnight) {
        self.tasks = tasks
        self.names = names
        self.today = today
        self.boundary = boundary
    }

    private func settled(_ task: TaskItem, was: TaskItem?, changes: [TaskEdit]) -> TaskItem {
        guard let day = today() else { return task }
        return TodayPool.settled(task, was: was, changes: changes, today: day, boundary: boundary)
    }

    func failScans(with error: Error?) { scanError = error }
    func setBodyReadable(_ readable: Bool, of name: String) {
        if readable { unreadableBodies.remove(name) } else { unreadableBodies.insert(name) }
    }
    func holdScans(at gate: AsyncGate) { scanGate = gate }

    /// Like the vault scanner, the list of notes is taken first and read later.
    func load() async throws -> VaultScanResult {
        scanCount += 1
        let listed = tasks
        await scanGate?.pass()
        if let scanError { throw scanError }
        return VaultScanResult(tasks: listed, fileProblems: [], conflicted: [])
    }

    func apply(_ changes: [TaskEdit], to task: TaskItem) async throws -> TaskWriteResult {
        let updated = settled(task.applying(changes), was: task, changes: changes)
        tasks = tasks.map { $0.name == task.name ? updated : $0 }
        return TaskWriteResult(task: updated, hadConflict: false)
    }

    func reorder(_ ids: [TaskID]) async throws -> [TaskItem] {
        tasks = tasks.inStoreOrder
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(ids)
        let places = tasks.indices.filter { wanted.contains(tasks[$0].id) }
        for (place, task) in zip(places, ids.compactMap { byID[$0] }) { tasks[place] = task }
        for index in tasks.indices { tasks[index].storeOrder = index }
        return tasks
    }

    func text(of task: TaskItem) async throws -> String {
        guard !unreadableBodies.contains(task.name) else { throw CocoaError(.fileReadCorruptFile) }
        return bodies[task.name] ?? "Заметка к задаче."
    }

    func setText(_ body: String, of task: TaskItem, basedOn original: String?) async throws -> TaskWriteResult {
        let latest = try await text(of: task)
        let saved: String
        if let original {
            guard let merged = MarkdownMerge.combine(base: original, latest, body) else {
                throw TaskStoreError.concurrentEdit(task.name)
            }
            saved = merged
        } else {
            saved = body
        }
        bodies[task.name] = saved
        bodyWrites.append(saved)
        return TaskWriteResult(task: task, hadConflict: original.map { $0 != latest } ?? false, savedText: saved)
    }

    func rename(_ task: TaskItem, to newName: String, dependents: [TaskItem]) async throws -> TaskItem {
        var renamed = task
        renamed.name = newName
        let rename = { (names: [String]) in NameReferences.renaming(names, from: task.name, to: newName) }
        tasks = tasks.map { item in
            guard item.name != task.name else { return renamed }
            var updated = item
            updated.projects = rename(item.projects)
            return updated
        }
        return renamed
    }

    func delete(_ task: TaskItem) async throws -> TrashedNote? {
        tasks.removeAll { $0.id == task.id }
        filed.removeAll { $0.id == task.id }
        let note = TrashedNote(id: ".trash/\(task.name).md", name: task.name, trashedAt: nil)
        trashed[note.id] = task
        return note
    }

    func notes() async throws -> [TrashedNote] {
        trashed.map { TrashedNote(id: $0.key, name: $0.value.name, trashedAt: nil) }.sorted { $0.name < $1.name }
    }
    func text(of note: TrashedNote) async throws -> String { bodies[note.name] ?? "" }
    func restore(_ note: TrashedNote) async throws -> String {
        guard let task = trashed.removeValue(forKey: note.id) else { throw CocoaError(.fileNoSuchFile) }
        tasks.append(task)
        return task.name
    }
    func deletePermanently(_ note: TrashedNote) async throws { trashed[note.id] = nil }
    func erase() async throws { trashed.removeAll() }
    /// The note moves to the done folder, as in the vault: the id says so.
    func fileAway(_ task: TaskItem) async throws -> TaskItem {
        tasks.removeAll { $0.id == task.id }
        var moved = task
        moved.id = TaskID("TaskNotes/Done/\(task.name).md")
        filed.append(moved)
        return moved
    }
    func filedTasks() async throws -> [TaskItem] { filed }
    func unfile(_ task: TaskItem) async throws -> TaskItem {
        filed.removeAll { $0.id == task.id }
        var reopened = task.applying([.reopen])
        reopened.id = TaskID("TaskNotes/Tasks/\(task.name).md")
        tasks.append(reopened)
        return reopened
    }
    func backup(_ tasks: [TaskItem], reason: String) async throws {}

    func create(_ draft: NoteDraft, named name: String) async throws -> TaskItem {
        var task = settled(draft.note, was: nil, changes: [])
        task.name = name
        task.id = TaskID("TaskNotes/Tasks/\(name).md")
        tasks.append(task)
        if !draft.body.isEmpty { bodies[name] = draft.body }
        return task
    }
    nonisolated func nameProblem(in name: String) -> NoteNameProblem? { names.problem(in: name) }
    func externalURL(for task: TaskItem) async -> URL? { nil }
    func chosenFolder() async -> ChosenFolder { ChosenFolder() }
    func versions(of name: String) async throws -> [NoteVersion] { [] }
    func resolve(_ name: String, text: String, basedOn versions: [NoteVersion]) async throws {}
}
#endif
