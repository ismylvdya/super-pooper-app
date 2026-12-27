import Foundation

/// Family deletion, the day's look, Obsidian links and backups.
extension TaskFileStore: TaskTrash, TaskFamilyDeleting, DayMirroring, ExternalLinking, TaskBackups, FolderInspecting {
    func delete(_ task: TaskItem) async throws -> TrashedNote? {
        try await deleteFamily(task)
    }

    func deleteFamily(_ task: TaskItem) async throws -> TrashedNote? {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            let rootIsHabit = snapshot.habits[id] != nil
            let taken = snapshot.document.remove(where: { $0.id == id && (rootIsHabit ? $0.completed == nil : true) })
            guard taken != nil || rootIsHabit else { throw TaskStoreError.fileMissing(task.name) }
            var family = taken?.entry ?? TaskEntry(name: task.name)
            family.id = id
            collectLinkedChildren(of: &family, from: &snapshot.document)

            var deletedHabits: [String] = []
            var deletedNames: [String] = []
            func visit(_ entry: TaskEntry) {
                for child in entry.children { visit(child) }
                if let id = entry.id, snapshot.habits[id] != nil {
                    if rootIsHabit {
                        deletedHabits.append(id)
                        deletedNames.append(TaskLineIDs.open(entry.name))
                    } else {
                        var kept = entry
                        kept.children = []
                        kept.parent = nil
                        snapshot.document.insert(kept, into: .soon, atTop: true)
                    }
                } else {
                    deletedNames.append(TaskLineIDs.open(entry.name))
                }
            }
            visit(family)
            let attachments = deletedHabits.flatMap { id in
                [habitsFolder(root: root).appendingPathComponent(id + ".json"), historyURL(for: id, root: root)]
            }.filter { snapshot.source[$0] != nil }
            for url in attachments {
                guard !ubiquity.hasConflicts(url), ubiquity.isCurrent(url),
                      try fileSystem.read(url).text == snapshot.source[url] else {
                    throw TaskStoreError.concurrentEdit(url.lastPathComponent)
                }
            }
            let pending = makeDeletedFamily(task: task, family: family, attachments: attachments, snapshot: snapshot, root: root)
            for id in deletedHabits {
                while snapshot.document.remove(in: .done, where: { $0.id == id }) != nil {}
            }
            // Suppress rewriting the just-deleted histories before removing their files.
            snapshot.historyIDs.subtract(deletedHabits)
            snapshot.original = snapshot.original.withoutHistory(ids: Set(deletedHabits))
            try permanentDeletions.record(deletedNames, in: root)
            try await write(snapshot.document, basedOn: snapshot, root: root)
            for url in attachments { try fileSystem.remove(url) }
            try keepDeletion(pending)
            return pending.note
        }
    }

    /// Persist the pool's section and row order, and the current lines of repeating items.
    func mirror(_ day: DayMirror) async throws -> [TaskID: TaskDue]? {
        try await location.withRoot { root -> [TaskID: TaskDue]? in
            var snapshot = try await read(root: root)
            guard changedLook(in: snapshot) == nil, conflictedFiles(root: root, snapshot: snapshot).isEmpty else { return nil }
            let date = today()
            let pooled = day.sections.flatMap(\.names)
            let names = pooled + day.timed.keys.sorted().filter { !pooled.containsNoteName($0) }
            var seen: Set<String> = []
            let current = names.compactMap { name -> TaskEntry? in
                guard let id = snapshot.id(ofName: name), let file = snapshot.habits[id], seen.insert(id).inserted else { return nil }
                let existing = snapshot.document.openLine(of: id)
                if let existing, logicalDay(of: existing) == date, existing.box != .open { return existing }
                return habitLine(file, item: habit(of: file, snapshot: snapshot), date: date, time: day.timed[name],
                                 isOverdue: existing.map { logicalDay(of: $0) == date && $0.isOverdue } == true)
            }
            var document = snapshot.document
            setDayMarkerIfMissing(in: &document)
            let waiting = waitingHabitLines(except: seen, skipped: day.skipped, snapshot: snapshot, today: date)
            placeHabitLines(current + waiting, in: &document)
            if let next = document.sections.firstIndex(where: { $0.kind == .soon }) {
                let oldHeadings = document.sections[next].poolHeadings
                let headings = day.sections.map(\.title)
                document.sections[next].poolHeadings = headings.isEmpty ? oldHeadings : headings
                let placements = Dictionary(day.sections.flatMap { section in
                    section.names.map { ($0.noteName, PoolSectionTag.tag(ofTitle: section.title)) }
                }, uniquingKeysWith: { first, _ in first })
                let rank = Dictionary(pooled.enumerated().map { ($1.noteName, $0) }, uniquingKeysWith: min)
                for group in document.sections[next].groups.indices {
                    var entries = document.sections[next].groups[group].entries
                    for index in entries.indices {
                        let entry = entries[index]
                        if let tag = placements[entry.name.noteName], !entry.isChecked || entry.id.map({ snapshot.habits[$0] != nil }) == true {
                            entries[index].inTodayPool = entry.date == nil || logicalDay(of: entry) == date
                            entries[index].poolSection = entries[index].inTodayPool ? tag : nil
                        } else if entry.id.map({ snapshot.habits[$0] != nil }) == true || entry.date != nil && logicalDay(of: entry) != date {
                            entries[index].inTodayPool = false
                            entries[index].poolSection = nil
                        }
                    }
                    let ranked = entries.indices.filter { entries[$0].inTodayPool && rank[entries[$0].name.noteName] != nil }
                    let sorted = ranked.map { entries[$0] }.sorted { rank[$0.name.noteName, default: .max] < rank[$1.name.noteName, default: .max] }
                    for (index, entry) in zip(ranked, sorted) { entries[index] = entry }
                    document.sections[next].groups[group].entries = entries
                }
            }
            try await write(document, basedOn: snapshot, root: root)
            snapshot.document = document
            lookMemory.save(look(of: snapshot))
            var lines: [TaskID: TaskDue] = [:]
            for id in snapshot.habits.keys {
                if let line = document.openLine(of: id), let date = line.date { lines[TaskID(id)] = TaskDue(day: date, time: line.time) }
            }
            return lines
        }
    }

    func changedLook() async -> DayLook? {
        (try? await location.withRoot { root in changedLook(in: try await read(root: root)) }) ?? nil
    }

    func currentLook() async -> DayLook? {
        try? await location.withRoot { root in
            let snapshot = try await read(root: root)
            return snapshot.document.prelude.contains(dayMarker) ? look(of: snapshot) : nil
        }
    }

    func accept(_ look: DayLook) async {
        lookMemory.save(look)
    }

    func lastLook() async -> DayLook? {
        lookMemory.load()
    }

    /// The file's look when it is about today and differs from what this device last saw. A file about another day has
    /// no news: the day has turned, and its sections start anew.
    private func changedLook(in snapshot: Snapshot) -> DayLook? {
        guard snapshot.document.prelude.contains(dayMarker) else { return nil }
        let look = look(of: snapshot)
        return lookMemory.load().map { look.differs(from: $0) } ?? true ? look : nil
    }

    /// The habits' lines of today in Next actions (their times), and the habits taken out of today.
    private func look(of snapshot: Snapshot) -> DayLook {
        let habits = snapshot.habits
        let day = today()
        var look = DayLook()
        look.poolHeadings = snapshot.document.sections.first { $0.kind == .soon }?.poolHeadings
        var times: [String: LocalTime] = [:]
        snapshot.document.walk { entry, section, parent, _ in
            guard section != .done, section != .trash, section != .archive, let id = entry.id,
                  let file = habits[id] else { return }
            let date = logicalDay(of: entry) ?? (entry.inTodayPool ? day : nil)
            if date == day {
                if let time = entry.time { times[entry.name] = time }
                else if section == .soon && (entry.inTodayPool || parent != nil) { look.untimed.append(entry.name) }
                else if entry.box == .open { look.skipped.append(entry.name) }
            } else if let date, date > day, let (item, schedule) = schedule(of: file, snapshot: snapshot), schedule.occurs(on: day),
                      !isClosed(item, on: day) {
                look.skipped.append(entry.name)
            }
        }
        look.times = times
        return look
    }

    var dayMarker: String { format.dayMarkerPrefix + today().isoString + format.dayMarkerSuffix }

    func setDayMarkerIfMissing(in document: inout TaskDocument) {
        if document.recordedDay(format: format) == nil { setDayMarker(in: &document) }
    }

    func setDayMarker(in document: inout TaskDocument) {
        document.prelude.removeAll { $0.hasPrefix(format.dayMarkerPrefix) && $0.hasSuffix(format.dayMarkerSuffix) }
        let end = document.prelude.first == "---" ? document.prelude.dropFirst().firstIndex(of: "---") : nil
        document.prelude.insert(dayMarker, at: end.map { $0 + 1 } ?? 0)
    }

    // MARK: - Beyond the file

    func backup(_ tasks: [TaskItem], reason: String) async throws {
        try await location.withRoot { root in
            let repeating = tasks.filter(\.isHabit).flatMap { task in
                [habitsFolder(root: root).appendingPathComponent(task.id.value + ".json"), historyURL(for: task.id.value, root: root)]
            }
            let urls = ([fileURL(root: root)] + separateFiles(root: root).map(\.1) + repeating).filter(fileSystem.fileExists)
            guard !urls.isEmpty else { return }
            _ = try backups.backup(urls, reason: reason)
        }
    }

    /// `obsidian://superpooper-line?vault=…&file=…&line=…&name=…`: the tasks file on the item's line (a habit's open one), by the
    /// app's plugin for Obsidian.
    func externalURL(for task: TaskItem) async -> URL? {
        let settings = vaultSettings()
        return try? await location.withRoot { root in
            let document = try await read(root: root).document
            let active = fileURL(root: root)
            let section = place(of: task.id.value, in: document)?.section
            let destination = separateFiles(root: root).first { $0.0 == section }?.1
            let target = [destination, active].compactMap { $0 }.compactMap { url -> (URL, TaskDocument.OpenLine)? in
                guard fileSystem.fileExists(url), let text = try? fileSystem.read(url).text,
                      let line = document.openLine(of: task.id.value, format: format, in: text) else { return nil }
                return (url, line)
            }.first
            let url = target?.0 ?? destination ?? active
            return ObsidianLink.url(relativePath: VaultPaths.relative(url, to: root), root: root, folder: chosenFolder(root: root),
                                    vaultName: settings.obsidianVault, pathPrefix: settings.obsidianPathPrefix, obsidian: obsidian,
                                    line: target?.1)
        }
    }

    func chosenFolder() async -> ChosenFolder {
        (try? await location.withRoot { root in chosenFolder(root: root) }) ?? ChosenFolder()
    }

    private func chosenFolder(root: URL) -> ChosenFolder {
        ChosenFolder(isWholeVault: VaultPaths.isWholeVault(root, configFolder: obsidian.configFolder, exists: fileSystem.fileExists),
                     obsidianPlace: VaultPaths.obsidianPlace(of: root, vaultsFolder: obsidian.vaultsFolder))
    }
}
