import Foundation

extension TaskFileStore {
    /// Restore the old archive before retiring both legacy files. A retry after a partial write
    /// keeps the active copy that was already restored.
    func migrateRetiredLists(_ snapshot: inout Snapshot, root: URL) async throws {
        let retired = [archiveURL(root: root), trashURL(root: root)].filter { snapshot.source[$0] != nil }
        let archived = snapshot.document.sections.first { $0.kind == .archive }
        let discarded = snapshot.document.sections.first { $0.kind == .trash }
        let legacyFolder = habitsTrash(root: root)
        let hasLegacySettings = fileSystem.fileExists(legacyFolder)
        let oldSettings = hasLegacySettings ? try fileSystem.contents(of: legacyFolder) : []
        let names = Set(oldSettings.map { ICloudPlaceholder.realName(of: $0.lastPathComponent) ?? $0.lastPathComponent })
        let discardedSettings = names.sorted().filter { $0.hasSuffix(".json") }
            .map { legacyFolder.appendingPathComponent($0, isDirectory: false) }
        for original in discardedSettings {
            try await ensureDownloaded(original)
            if ubiquity.hasConflicts(original) { throw TaskStoreError.versionConflict(original.lastPathComponent) }
            guard fileSystem.fileExists(original), ubiquity.isCurrent(original) else {
                throw TaskStoreError.notDownloaded(original.lastPathComponent)
            }
        }
        let archivedHabits = snapshot.habits.values.filter(\.isArchived)
        guard !retired.isEmpty || archived?.groups.contains(where: { !$0.entries.isEmpty }) == true
                || discarded?.groups.contains(where: { !$0.entries.isEmpty }) == true
                || !archivedHabits.isEmpty || !discardedSettings.isEmpty else { return }
        let activeFile = fileURL(root: root)
        let settings = archivedHabits.map { habitsFolder(root: root).appendingPathComponent($0.id + ".json") }
        let originals = ([activeFile] + retired + settings).filter(fileSystem.fileExists)
        _ = try backups.backup(originals, reason: "retire-task-lists")
        _ = try backups.backup(discardedSettings, reason: "retire-deleted-habit-settings")
        let discardedText = try discardedSettings.map { try fileSystem.read($0).text }

        var active: [NoteName: [TaskEntry]] = [:]
        snapshot.document.walk { entry, section, _, _ in
            if TaskSection.open.contains(section) { active[entry.name.noteName, default: []].append(entry) }
        }
        func comparable(_ original: TaskEntry) -> TaskEntry {
            var entry = original
            if !entry.writesID { entry.id = nil }
            entry.inTodayPool = false
            entry.poolSection = nil
            entry.children = entry.children.map(comparable)
            return entry
        }
        func restore(_ original: TaskEntry) -> TaskEntry {
            var entry = original
            entry.name = UniqueName.free(entry.name) { active[$0.noteName] != nil }
            if !entry.writesID { entry.id = TaskLineIDs.open(entry.name) }
            entry.inTodayPool = false
            entry.poolSection = nil
            active[entry.name.noteName, default: []].append(entry)
            entry.children = entry.children.map(restore)
            return entry
        }
        if let archived {
            for group in archived.groups.reversed() {
                for entry in group.entries.reversed() {
                    let same = active[entry.name.noteName, default: []].contains { comparable($0) == comparable(entry) }
                    if !same { snapshot.document.insert(restore(entry), into: .soon, atTop: true) }
                }
            }
        }
        var deleted: [String] = []
        snapshot.document.walk { entry, section, _, _ in
            if section == .trash, active[entry.name.noteName] == nil { deleted.append(TaskLineIDs.open(entry.name)) }
        }
        if !deleted.isEmpty { try permanentDeletions.record(deleted, in: root) }
        for index in snapshot.document.sections.indices where [.archive, .trash].contains(snapshot.document.sections[index].kind) {
            snapshot.document.sections[index].groups = [TaskDocument.Group(title: nil)]
            snapshot.document.sections[index].other = []
        }
        for var file in archivedHabits {
            file.isArchived = false
            try await write(file, basedOn: snapshot, root: root)
            snapshot.habits[file.id] = file
        }
        try await write(snapshot.document, basedOn: snapshot, root: root)
        for file in retired {
            guard !ubiquity.hasConflicts(file), ubiquity.isCurrent(file),
                  try fileSystem.read(file).text == snapshot.source[file] else {
                throw TaskStoreError.concurrentEdit(file.lastPathComponent)
            }
            try fileSystem.remove(file)
        }
        for (file, before) in zip(discardedSettings, discardedText) {
            guard !ubiquity.hasConflicts(file), ubiquity.isCurrent(file), try fileSystem.read(file).text == before else {
                throw TaskStoreError.concurrentEdit(file.lastPathComponent)
            }
            try fileSystem.remove(file)
        }
        if hasLegacySettings, try fileSystem.contents(of: legacyFolder).isEmpty { try fileSystem.remove(legacyFolder) }
        snapshot = try await read(root: root)
    }
}

private extension TaskSection {
    static let open: [Self] = [.soon, .halfYear, .someday]
}
