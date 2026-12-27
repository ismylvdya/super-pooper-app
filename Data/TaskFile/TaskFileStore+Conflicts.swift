import Foundation

extension TaskFileStore: VersionConflictResolving {
    func conflictedFiles(root: URL, snapshot: Snapshot) -> [String] {
        let urls = Set(snapshot.source.keys).union([fileURL(root: root)] + separateFiles(root: root).map(\.1))
        return urls.filter { ubiquity.hasConflicts($0) }.map(\.lastPathComponent).sorted()
    }

    func resolveMarkdownConflicts(_ names: [String], snapshot: Snapshot, root: URL) -> Bool {
        let active = fileURL(root: root)
        let companions = separateFiles(root: root).map(\.1)
        var resolved = false
        for url in [active] + companions where names.contains(url.lastPathComponent) {
            do {
                let versions = try ubiquity.versions(of: url)
                guard NoteVersion.canResolve(versions), let current = versions.first?.text,
                      versions.allSatisfy({ $0.text != nil }) else { continue }
                let copies = Set(versions.compactMap(\.text))
                let chosen: String?
                if copies.count == 1 {
                    chosen = current
                } else if url == trashURL(root: root), copies.count == 2, let other = copies.first(where: { $0 != current }) {
                    if isPurgedCopy(other, comparedTo: current, root: root) {
                        chosen = current
                    } else if isPurgedCopy(current, comparedTo: other, root: root) {
                        chosen = other
                    } else {
                        chosen = nil
                    }
                } else if url == active, copies.count == 2,
                          companions.allSatisfy({ ubiquity.isCurrent($0) && !names.contains($0.lastPathComponent) }),
                          let other = copies.first(where: { $0 != current }) {
                    chosen = recoveredMarkdown(current, other: other, snapshot: snapshot, active: active, companions: companions, root: root)
                } else {
                    chosen = nil
                }
                guard let chosen else { continue }
                try backups.backupVersions(versions, fileName: url.lastPathComponent)
                try ubiquity.resolve(url, text: chosen, basedOn: Set(versions))
                if pendingMarkdownWrite?.url == url { pendingMarkdownWrite = nil }
                resolved = true
            } catch {
                // The file stays in the review list if it changed again or its backups could not be verified.
                continue
            }
        }
        return resolved
    }

    private func recoveredMarkdown(_ current: String, other: String, snapshot: Snapshot, active: URL,
                                   companions: [URL], root: URL) -> String? {
        let elsewhere = companions.compactMap { snapshot.source[$0] }
            .reduce(into: Set(snapshot.habits.values.map { TaskLineIDs.open($0.name) })) { names, text in
                TaskDocument(text: text, format: format).walk { entry, _, _, _ in
                    names.insert(TaskLineIDs.open(entry.name))
                }
            }

        let candidates = Set(taskCounts(in: current).keys).union(taskCounts(in: other).keys)
        let purged = permanentDeletions.names(matching: candidates, in: root)
        if isPurgedCopy(other, comparedTo: current, root: root) { return current }
        guard let edit = pendingMarkdownWrite, edit.url == active, [current, other].contains(edit.written) else { return nil }

        let markdown = current == edit.written ? other : current
        guard let merged = MarkdownMerge.combine(base: edit.base, markdown, edit.written),
              safeTaskCounts(in: merged, current: current, other: other, excluding: elsewhere.union(purged)) else {
            return nil
        }
        return merged
    }

    private func safeTaskCounts(in text: String, current: String, other: String, excluding elsewhere: Set<String>) -> Bool {
        let baseline = taskCounts(in: current)
        let allowed = baseline.merging(taskCounts(in: other), uniquingKeysWith: max)
        return taskCounts(in: text).allSatisfy { name, count in
            count <= allowed[name, default: 0] && (!elsewhere.contains(name) || count <= baseline[name, default: 0])
        }
    }

    private func taskCounts(in text: String) -> [String: Int] {
        var result: [String: Int] = [:]
        TaskDocument(text: text, format: format).walk { entry, _, _, _ in
            result[TaskLineIDs.open(entry.name), default: 0] += 1
        }
        return result
    }

    private func isPurgedCopy(_ copy: String, comparedTo current: String, root: URL) -> Bool {
        let edits = LineEdit.between(current.components(separatedBy: "\n"), and: copy.components(separatedBy: "\n"))
        guard !edits.isEmpty, edits.allSatisfy({ $0.range.isEmpty }) else { return false }
        let added = edits.flatMap(\.replacement)
        let names = added.compactMap { TaskEntry(line: $0, format: format).map { TaskLineIDs.open($0.name) } }
        guard names.count == added.count else { return false }
        let removed = Set(names)
        return removed.isDisjoint(with: taskCounts(in: current).keys)
            && permanentDeletions.names(matching: removed, in: root) == removed
    }

    func versions(of name: String) async throws -> [NoteVersion] {
        try await location.withRoot { root in
            let url = try conflictURL(name, root: root)
            guard ubiquity.hasConflicts(url) else { return [] }
            if !ubiquity.isDownloaded(url) { try? ubiquity.startDownloading(url) }
            return try ubiquity.versions(of: url)
        }
    }

    func resolve(_ name: String, text: String, basedOn versions: [NoteVersion]) async throws {
        try await location.withRoot { root in
            let url = try conflictURL(name, root: root)
            let reviewed = Set(versions)
            guard NoteVersion.canResolve(versions), reviewed.count > 1, Set(try ubiquity.versions(of: url)) == reviewed else {
                throw TaskStoreError.concurrentEdit(name)
            }
            if url.pathExtension == "json" {
                guard let file = try? JSONDecoder().decode(HabitFile.self, from: Data(text.utf8)),
                      file.id == url.deletingPathExtension().lastPathComponent else {
                    throw TaskStoreError.invalidResolution(name)
                }
            }
            if name.hasSuffix(format.habitHistorySuffix) {
                let id = String(name.dropLast(format.habitHistorySuffix.count))
                guard HabitHistoryCSV.decode(text, id: id, name: id, format: format) != nil else {
                    throw TaskStoreError.invalidResolution(name)
                }
            }
            try backups.backupVersions(versions, fileName: name)
            try ubiquity.resolve(url, text: text, basedOn: reviewed)
            if pendingMarkdownWrite?.url == url { pendingMarkdownWrite = nil }
        }
    }

    private func conflictURL(_ name: String, root: URL) throws -> URL {
        let active = fileURL(root: root)
        let legacy = active.deletingLastPathComponent().appendingPathComponent(format.legacyFile)
        let archives = separateFiles(root: root).map(\.1)
        let files = [active, oldArchiveURL(for: active), legacy] + archives + archives.map(oldArchiveURL(for:))
        if let file = files.first(where: { $0.lastPathComponent == name }) { return file }
        guard name == (name as NSString).lastPathComponent, name.hasSuffix(".json") || name.hasSuffix(format.habitHistorySuffix) else {
            throw TaskStoreError.fileMissing(name)
        }
        return habitsFolder(root: root).appendingPathComponent(name)
    }
}
