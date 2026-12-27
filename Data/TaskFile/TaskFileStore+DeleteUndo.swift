import Foundation

extension TaskFileStore {
    struct DeletedFamily: Codable, Sendable {
        struct Branch: Codable, Sendable {
            let entry: TaskEntry
            let location: TaskSection
            let parent: String?
            let index: Int
        }

        let root: URL
        let note: TrashedNote
        let expires: Date
        let branches: [Branch]
        let retainedHabits: Set<String>
        let attachments: [URL: String]
    }

    func makeDeletedFamily(task: TaskItem, family: TaskEntry, attachments: [URL],
                           snapshot: Snapshot, root: URL) -> DeletedFamily {
        var ids: Set<String> = []
        func collect(_ entry: TaskEntry) {
            if let id = entry.id { ids.insert(id) }
            entry.children.forEach(collect)
        }
        collect(family)
        var branches: [DeletedFamily.Branch] = []
        snapshot.original.walk { entry, section, parent, index in
            guard let id = entry.id, ids.contains(id),
                  !(parent?.id.map(ids.contains) ?? false),
                  section != .done || !entry.writesID else { return }
            branches.append(.init(entry: entry, location: section, parent: parent?.id, index: index))
        }
        let now = backups.clock()
        return DeletedFamily(root: root, note: TrashedNote(id: UUID().uuidString, name: task.name, trashedAt: now, task: task),
                             expires: now.addingTimeInterval(60 * rules.vault.deleteUndoMinutes), branches: branches,
                             retainedHabits: task.isHabit ? [] : ids.intersection(snapshot.habits.keys),
                             attachments: snapshot.source.filter { attachments.contains($0.key) })
    }

    private var deletionStore: JSONFileStore { JSONFileStore(directory: backups.directory.deletingLastPathComponent()) }
    private static let deletionFile = "delete-undo.json"

    func keepDeletion(_ family: DeletedFamily) throws {
        try deletionStore.write(family, to: Self.deletionFile)
        let wait = max(0, family.expires.timeIntervalSince(backups.clock()))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            await self?.forgetExpiredDeletion()
        }
    }

    private func forgetExpiredDeletion() { _ = pendingDeletion() }

    private func clearDeletion() {
        deletionStore.remove(Self.deletionFile)
    }

    private func pendingDeletion() -> DeletedFamily? {
        guard let family = deletionStore.read(DeletedFamily.self, from: Self.deletionFile) else { return nil }
        guard family.expires > backups.clock() else { clearDeletion(); return nil }
        return family
    }

    func notes() async throws -> [TrashedNote] {
        guard let family = pendingDeletion() else { return [] }
        return try await location.withRoot { root in root == family.root ? [family.note] : [] }
    }

    func text(of note: TrashedNote) async throws -> String {
        guard let pending = pendingDeletion(), pending.note.id == note.id else { return "" }
        return pending.branches.first?.entry.note.joined(separator: "\n") ?? ""
    }

    func restore(_ note: TrashedNote) async throws -> String {
        try await location.withRoot { root in
            guard let pending = pendingDeletion(), pending.note.id == note.id, root == pending.root else {
                throw TaskStoreError.fileMissing(note.name)
            }
            var snapshot = try await read(root: root)
            if !pending.attachments.isEmpty { try fileSystem.createFolder(habitsFolder(root: root)) }
            let changes = pending.attachments.map { FileChange(url: $0.key, base: nil, text: $0.value, mergeMarkdown: false) }

            func restoreNames(_ entry: inout TaskEntry) {
                if !entry.writesID {
                    entry.name = UniqueName.free(entry.name) { snapshot.isTaken($0) }
                    let id = TaskLineIDs.open(entry.name)
                    entry.id = id
                    snapshot.names[id] = entry.name
                }
                for index in entry.children.indices { restoreNames(&entry.children[index]) }
            }

            var restoredName = note.name
            for branch in pending.branches {
                var entry = branch.entry
                if branch.location != .done {
                    func useRetainedHabits(_ branch: inout TaskEntry) {
                        if let id = branch.id, pending.retainedHabits.contains(id),
                           var live = snapshot.document.remove(where: { $0.id == id && $0.completed == nil })?.entry {
                            live.children = branch.children
                            live.parent = branch.parent
                            branch = live
                        }
                        for index in branch.children.indices { useRetainedHabits(&branch.children[index]) }
                    }
                    useRetainedHabits(&entry)
                    restoreNames(&entry)
                }
                if branch.entry.name == note.name { restoredName = entry.name }
                if let parent = branch.parent, snapshot.document.insert(entry, under: parent, at: branch.index) { continue }
                snapshot.document.insert(entry, into: branch.location, at: branch.index)
            }
            try await write(snapshot.document, basedOn: snapshot, root: root, additional: changes)
            clearDeletion()
            return restoredName
        }
    }

    func deletePermanently(_ note: TrashedNote) async throws {
        if pendingDeletion()?.note.id == note.id { clearDeletion() }
    }

    func erase() async throws { clearDeletion() }
}
