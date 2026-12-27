import Foundation

extension TaskFileStore {
    func writeWithRetry<T>(_ operation: (URL) async throws -> T) async throws -> T {
        try await location.withRoot { root in
            do {
                return try await operation(root)
            } catch TaskStoreError.staleWrite {
                return try await operation(root)
            } catch TaskStoreError.versionConflict(let name) {
                let snapshot = try await read(root: root)
                let conflicts = conflictedFiles(root: root, snapshot: snapshot)
                guard resolveMarkdownConflicts(conflicts, snapshot: snapshot, root: root) else {
                    throw TaskStoreError.versionConflict(name)
                }
                return try await operation(root)
            }
        }
    }

    struct FileChange: Sendable {
        let url: URL
        let base: String?
        let text: String
        let mergeMarkdown: Bool
    }

    /// Copy/move operations put the destination first so a failed disk write leaves a duplicate, never a missing task.
    func write(_ document: TaskDocument, basedOn snapshot: Snapshot, root: URL, activeFirst: Bool = false,
               habit: HabitFile? = nil, tracksLocalEdit: Bool = false, additional: [FileChange] = []) async throws {
        let active = fileURL(root: root)
        let archives: [(TaskSection, URL)] = [(.done, doneURL(root: root))]
        let visible = document.writingHabitParentNames(snapshot.habits.mapValues(\.name)).withoutHistory(ids: snapshot.historyIDs)
        let previous = snapshot.original.writingHabitParentNames(snapshot.habits.mapValues(\.name)).withoutHistory(ids: snapshot.historyIDs)
        let changes = archives.compactMap { section, url -> FileChange? in
            guard snapshot.requiresMigration || previous.sections.first(where: { $0.kind == section })
                != visible.sections.first(where: { $0.kind == section }) || snapshot.source[url] == nil else { return nil }
            let original = snapshot.source[url]
            return markdownChange(url, from: previous.archiveText(in: section, format: format, preserving: original),
                                  to: visible.archiveText(in: section, format: format, preserving: original), snapshot: snapshot)
        }
        let openChange = markdownChange(active, from: previous.tasksText(format: format),
                                        to: visible.tasksText(format: format), snapshot: snapshot)
        let open = [openChange].compactMap { $0 }
        let markdown = activeFirst ? open + changes : changes + open
        if snapshot.hasInlineArchive {
            let originals = ([active] + archives.map(\.1)).filter { snapshot.source[$0] != nil }
            _ = try backups.backup(originals, reason: "split-task-files-\(UUID().uuidString)")
        }
        let history = historyChanges(document, basedOn: snapshot, root: root)
        if snapshot.requiresMigration, let original = snapshot.source[doneURL(root: root)],
           !TaskDocument(text: original, format: format).historyRows(ids: snapshot.historyIDs).isEmpty {
            let originals = ([active, doneURL(root: root)] + history.map(\.url)).filter(fileSystem.fileExists)
            _ = try backups.backup(originals, reason: "habit-history-csv")
        }
        let oldCSVs = history.map(\.url).filter { snapshot.source[$0].map { !HabitHistoryCSV.isCurrent($0) } == true }
        if !oldCSVs.isEmpty { _ = try backups.backup(oldCSVs, reason: "checkbox-history-format") }
        if !history.isEmpty { try fileSystem.createFolder(habitsFolder(root: root)) }
        let habitChange = try habit.map { try change(for: $0, basedOn: snapshot, root: root) }
        try await commit(additional + [habitChange].compactMap { $0 } + history + markdown, track: tracksLocalEdit ? active : nil)
    }

    func write(_ habit: HabitFile, basedOn snapshot: Snapshot, root: URL) async throws {
        try await commit([try change(for: habit, basedOn: snapshot, root: root)])
    }

    private func change(for habit: HabitFile, basedOn snapshot: Snapshot, root: URL) throws -> FileChange {
        let folder = habitsFolder(root: root)
        try fileSystem.createFolder(folder)
        let url = folder.appendingPathComponent(habit.id + ".json")
        return FileChange(url: url, base: snapshot.source[url], text: try habit.text(), mergeMarkdown: false)
    }

    private func markdownChange(_ url: URL, from before: String, to after: String, snapshot: Snapshot) -> FileChange? {
        let base = snapshot.source[url]
        if snapshot.requiresMigration || base == nil {
            guard base != after else { return nil }
            return FileChange(url: url, base: base, text: after, mergeMarkdown: false)
        }
        guard before != after, let base else { return nil }
        if let merged = MarkdownMerge.combine(base: before, base, after) {
            return FileChange(url: url, base: base, text: merged, mergeMarkdown: true)
        }
        let projected = MarkdownMerge.apply(after, to: base, parsed: before)
        let verifies = TaskDocument(text: projected, format: format) == TaskDocument(text: after, format: format)
        return FileChange(url: url, base: base, text: verifies ? projected : after, mergeMarkdown: true)
    }

    func commit(_ changes: [FileChange], track active: URL? = nil) async throws {
        let changes = changes.filter { $0.base != $0.text }
        let written = try await fileSystem.update(changes.map(\.url)) { [ubiquity] latest, urls in
            try zip(changes.indices, urls).map { index, url in
                let change = changes[index]
                let current = latest[index]
                guard !ubiquity.hasConflicts(url) else { throw TaskStoreError.versionConflict(url.lastPathComponent) }
                guard ubiquity.isCurrent(url) else { throw TaskStoreError.notDownloaded(url.lastPathComponent) }
                if current == change.base || current == change.text { return change.text }
                if change.mergeMarkdown, let base = change.base, let current,
                   let merged = MarkdownMerge.combine(base: base, current, change.text) { return merged }
                throw TaskStoreError.staleWrite(url.lastPathComponent)
            }
        }
        for url in written.keys where url.lastPathComponent.hasSuffix(format.habitHistorySuffix) { historyCache[url] = nil }
        if let previous = pendingMarkdownWrite, active == nil, written[previous.url] != nil {
            pendingMarkdownWrite = nil
        }
        guard let active, let change = written[active] else { return }
        guard changes.count == 1, changes.first?.mergeMarkdown == true, let before = change.before else {
            pendingMarkdownWrite = nil
            return
        }
        let previous = pendingMarkdownWrite
        let base = previous.flatMap { $0.url == active && $0.written == before ? $0.base : nil } ?? before
        pendingMarkdownWrite = (active, base, change.after)
    }

    func migrateHabitSettings(_ snapshot: Snapshot, root: URL) async throws -> Bool {
        let migrated = try snapshot.habits.values.compactMap { habit -> FileChange? in
            let url = habitsFolder(root: root).appendingPathComponent(habit.id + ".json")
            guard let text = snapshot.source[url],
                  let fields = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  fields["timeEstimate"] != nil || !text.hasPrefix("\n") else { return nil }
            return try change(for: habit, basedOn: snapshot, root: root)
        }
        guard !migrated.isEmpty else { return false }
        _ = try backups.backup(migrated.map(\.url), reason: "remove-estimates")
        try await commit(migrated)
        return true
    }
}

extension TaskDocument {
    func writingHabitParentNames(_ names: [String: String]) -> TaskDocument {
        var result = self
        func renameLinks(_ entries: inout [TaskEntry]) {
            for index in entries.indices {
                if let name = entries[index].parent.flatMap({ names[$0] }) {
                    entries[index].parent = TaskLineIDs.open(name)
                }
                renameLinks(&entries[index].children)
            }
        }
        for section in result.sections.indices {
            for group in result.sections[section].groups.indices { renameLinks(&result.sections[section].groups[group].entries) }
        }
        return result
    }
}
