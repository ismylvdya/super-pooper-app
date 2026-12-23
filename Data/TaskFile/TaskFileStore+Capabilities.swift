import Foundation

/// The trash (a section of the file for tasks, a folder beside the habits for habits), the day's look, links into
/// Obsidian, backups and what the chosen folder is.
extension TaskFileStore: TaskTrash, TaskFamilyDeleting, DayMirroring, ExternalLinking, TaskBackups, FolderInspecting {
    private static let taskPrefix = "task:"
    private static let habitPrefix = "habit:"

    func delete(_ task: TaskItem) async throws -> TrashedNote? {
        try await deleteFamily(task)
    }

    func deleteFamily(_ task: TaskItem) async throws -> TrashedNote? {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if let habit = snapshot.habits[id] {
                let source = habitsFolder(root: root).appendingPathComponent(id + ".json")
                let destination = habitsTrash(root: root).appendingPathComponent(id + ".json")
                guard !ubiquity.hasConflicts(source) else { throw TaskStoreError.versionConflict(source.lastPathComponent) }
                guard ubiquity.isCurrent(source) else { throw TaskStoreError.notDownloaded(source.lastPathComponent) }
                let timestamp = fileSystem.modificationDate(of: source)
                var entry = TaskEntry(name: habit.name)
                entry.id = id
                entry.writesID = true
                entry.deleted = today()
                while let taken = snapshot.document.remove(in: .soon, where: { $0.id == id && $0.completed == nil }) {
                    entry.children += taken.entry.children
                }
                if let archived = snapshot.document.remove(in: .archive, where: { $0.id == id }) {
                    entry.children += archived.entry.children
                }
                collectLinkedChildren(of: &entry, from: &snapshot.document)
                snapshot.document.insert(entry, into: .trash, atTop: true)
                try fileSystem.move(source, to: destination)
                do {
                    guard fileSystem.isMoved(source, to: destination) else { throw TaskStoreError.notConfirmed(habit.name) }
                    try await write(snapshot.document, basedOn: snapshot, root: root)
                } catch {
                    if fileSystem.isMoved(source, to: destination) { try? fileSystem.move(destination, to: source) }
                    throw error
                }
                return TrashedNote(id: Self.habitPrefix + id, name: task.name, trashedAt: timestamp, hasDescription: task.hasDescription == true)
            }
            let originalParent = place(of: id, in: snapshot.document).flatMap { $0.parent ?? $0.tag }
            guard let taken = snapshot.document.remove(where: { $0.id == id }) else { throw TaskStoreError.fileMissing(task.name) }
            // A subtask that went along with its parent is in the trash already.
            guard taken.section != .trash else { return nil }
            var entry = taken.entry
            collectLinkedChildren(of: &entry, from: &snapshot.document)
            entry.deleted = today()
            entry.parent = originalParent
            snapshot.document.insert(entry, into: .trash, atTop: true)
            try await write(snapshot.document, basedOn: snapshot, root: root)
            TaskLineIDs.assign(to: &snapshot.document, habits: Set(snapshot.habits.keys))
            return TrashedNote(id: Self.taskPrefix + (snapshot.document.newest(named: entry.name, in: .trash) ?? id), name: entry.name, trashedAt: nil, hasDescription: task.hasDescription == true)
        }
    }

    func notes() async throws -> [TrashedNote] {
        try await location.withRoot { root in
            let snapshot = try await read(root: root)
            let calendar = Calendar.current
            var notes: [TrashedNote] = []
            for section in snapshot.document.sections where section.kind == .trash {
                for entry in section.groups.flatMap(\.entries) {
                    guard let id = entry.id, !entry.writesID else { continue }
                    notes.append(TrashedNote(id: Self.taskPrefix + id, name: entry.name, trashedAt: entry.deleted?.startDate(in: calendar),
                                             hasDescription: entry.note.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                                             task: item(entry, in: .trash, parent: nil, index: 0, snapshot: snapshot)))
                }
            }
            let folder = habitsTrash(root: root)
            if fileSystem.fileExists(folder) {
                for url in try fileSystem.contents(of: folder) where url.pathExtension == "json" {
                    guard let data = try fileSystem.read(url).text.data(using: .utf8),
                          let file = try? JSONDecoder().decode(HabitFile.self, from: data) else { continue }
                    notes.append(TrashedNote(id: Self.habitPrefix + file.id, name: file.name, trashedAt: fileSystem.modificationDate(of: url),
                                             hasDescription: !file.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                             task: file.item(parentName: file.parent.flatMap { snapshot.names[$0] }, marks: [:])))
                }
            }
            return notes.sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) }
        }
    }

    func text(of note: TrashedNote) async throws -> String {
        try await location.withRoot { root in
            if note.id.hasPrefix(Self.habitPrefix) {
                let url = habitsTrash(root: root).appendingPathComponent(String(note.id.dropFirst(Self.habitPrefix.count)) + ".json")
                guard let data = try fileSystem.read(url).text.data(using: .utf8) else { return "" }
                return try JSONDecoder().decode(HabitFile.self, from: data).note
            }
            let snapshot = try await read(root: root)
            return snapshot.document.entry(id: String(note.id.dropFirst(Self.taskPrefix.count)))?.note.joined(separator: "\n") ?? ""
        }
    }

    func restore(_ note: TrashedNote) async throws -> String {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            if note.id.hasPrefix(Self.habitPrefix) {
                let id = String(note.id.dropFirst(Self.habitPrefix.count))
                let url = habitsTrash(root: root).appendingPathComponent(id + ".json")
                guard let data = try fileSystem.read(url).text.data(using: .utf8) else { throw TaskStoreError.fileMissing(note.name) }
                var file = try JSONDecoder().decode(HabitFile.self, from: data)
                file.name = UniqueName.free(file.name) { snapshot.isTaken($0) }
                guard !ubiquity.hasConflicts(url) else { throw TaskStoreError.versionConflict(url.lastPathComponent) }
                guard ubiquity.isCurrent(url) else { throw TaskStoreError.notDownloaded(url.lastPathComponent) }
                if let family = snapshot.document.remove(in: .trash, where: { $0.id == id })?.entry {
                    snapshot.indexNames()
                    for var child in family.children {
                        recoverNames(in: &child, snapshot: &snapshot)
                        child.parent = id
                        snapshot.document.insert(child, into: .soon)
                    }
                    try await write(snapshot.document, basedOn: snapshot, root: root, activeFirst: true, habit: file)
                } else {
                    try await write(file, basedOn: snapshot, root: root)
                }
                try fileSystem.remove(url)
                return file.name
            }
            let id = String(note.id.dropFirst(Self.taskPrefix.count))
            guard var taken = snapshot.document.remove(where: { $0.id == id })?.entry else { throw TaskStoreError.fileMissing(note.name) }
            snapshot.indexNames()
            recoverNames(in: &taken, snapshot: &snapshot)
            let parent = taken.parent
            taken.parent = nil
            if let parent, snapshot.names[parent] != nil {
                let parentSection = place(of: parent, in: snapshot.document)?.section
                if parentSection == nil || parentSection == .done || !snapshot.document.insert(taken, under: parent) {
                    taken.parent = parent
                    snapshot.document.insert(taken, into: .soon)
                }
            } else {
                snapshot.document.insert(taken, into: .soon)
            }
            try await write(snapshot.document, basedOn: snapshot, root: root, activeFirst: true)
            return taken.name
        }
    }

    func deletePermanently(_ note: TrashedNote) async throws {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            if note.id.hasPrefix(Self.habitPrefix) {
                let id = String(note.id.dropFirst(Self.habitPrefix.count))
                let family = snapshot.document.remove(in: .trash, where: { $0.id == id })?.entry
                try permanentDeletions.record(family.map(deletedNames) ?? [TaskLineIDs.open(note.name)], in: root)
                try await write(snapshot.document, basedOn: snapshot, root: root)
                try fileSystem.remove(habitsTrash(root: root).appendingPathComponent(id + ".json"))
                return
            }
            let id = String(note.id.dropFirst(Self.taskPrefix.count))
            guard let family = snapshot.document.remove(in: .trash, where: { $0.id == id })?.entry else { return }
            try permanentDeletions.record(deletedNames(family), in: root)
            try await write(snapshot.document, basedOn: snapshot, root: root)
        }
    }

    func erase() async throws {
        try await writeWithRetry { root in
            let snapshot = try await read(root: root)
            var document = snapshot.document
            let folder = habitsTrash(root: root)
            var habitFiles: [(URL, HabitFile)] = []
            if fileSystem.fileExists(folder) {
                for url in try fileSystem.contents(of: folder) where url.pathExtension == "json" {
                    let text = try fileSystem.read(url).text
                    if let file = try? JSONDecoder().decode(HabitFile.self, from: Data(text.utf8)) {
                        habitFiles.append((url, file))
                    }
                }
            }
            var names = habitFiles.map { TaskLineIDs.open($0.1.name) }
            for section in document.sections.indices where document.sections[section].kind == .trash {
                for group in document.sections[section].groups.indices {
                    names += document.sections[section].groups[group].entries.flatMap(deletedNames)
                    document.sections[section].groups[group].entries.removeAll()
                }
            }
            if !names.isEmpty {
                try permanentDeletions.record(Array(Set(names)), in: root)
            }
            if document != snapshot.document {
                try await write(document, basedOn: snapshot, root: root)
            }
            for (url, _) in habitFiles where fileSystem.fileExists(url) {
                try fileSystem.remove(url)
            }
        }
    }

    private func deletedNames(_ entry: TaskEntry) -> [String] {
        [TaskLineIDs.open(entry.name)] + entry.children.flatMap(deletedNames)
    }

    // MARK: - The day's look

    /// The habits' lines as the day stands, at the top of Next actions: a line on today for each habit shown today, in
    /// the pool's order and then the timeline's, at the time it stands at today; the other habits (closed today, kept
    /// out of today, or not theirs today) on their next day (`waitingHabitLines`). A task's line says itself where it
    /// stands, so it is left as it is. A look changed elsewhere and not taken in yet is not written over: the next sync
    /// brings it in. Says where each habit's line stands now; nil when nothing was written.
    func mirror(_ day: DayMirror) async throws -> [TaskID: TaskDue]? {
        try await location.withRoot { root -> [TaskID: TaskDue]? in
            var snapshot = try await read(root: root)
            guard changedLook(in: snapshot) == nil, conflictedFiles(root: root, snapshot: snapshot).isEmpty else { return nil }
            let dayOfFile = today()
            let wasOverdue = Set(snapshot.habits.keys.filter { id in
                let line = snapshot.document.openLine(of: id)
                return line?.isOverdue == true && line?.date == dayOfFile
            })
            let line = { (name: String) -> TaskEntry? in
                guard let id = snapshot.id(ofName: name), let file = snapshot.habits[id] else { return nil }
                let item = self.habit(of: file, snapshot: snapshot)
                // A closed day's habit has its next line; its copy is in Done.
                if self.isClosed(item, on: dayOfFile) { return nil }
                return self.habitLine(file, item: item, date: dayOfFile, time: day.timed[name], isOverdue: wasOverdue.contains(id))
            }
            var document = snapshot.document
            guard document.sections.contains(where: { $0.kind == .soon }) else { return nil }

            let pooled = day.sections.flatMap(\.names)
            let timed = day.timed.keys.sorted().filter { !pooled.containsNoteName($0) }
            var seen: Set<String> = []
            let todays = (pooled + timed).compactMap(line).filter { seen.insert($0.id ?? $0.name).inserted }
            let placed = Set(todays.compactMap(\.id))
            // The habits' lines are made anew in their places, their subtasks staying under them.
            let habitLines = todays + waitingHabitLines(except: placed, skipped: day.skipped, snapshot: snapshot, today: dayOfFile)
            placeHabitLines(habitLines, in: &document, habits: Set(snapshot.habits.keys))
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
        var times: [String: LocalTime] = [:]
        for section in snapshot.document.sections where section.kind == .soon {
            for entry in section.groups.flatMap(\.entries) {
                guard let id = entry.id, let file = habits[id], let date = entry.date else { continue }
                if date == day {
                    if let time = entry.time { times[entry.name] = time } else { look.untimed.append(entry.name) }
                } else if date > day, let (item, schedule) = schedule(of: file, snapshot: snapshot), schedule.occurs(on: day),
                          !isClosed(item, on: day) {
                    // A habit whose day is today, waiting for a later one: it was taken out of today.
                    look.skipped.append(entry.name)
                }
            }
        }
        look.times = times
        return look
    }

    var dayMarker: String { format.dayMarkerPrefix + today().isoString + format.dayMarkerSuffix }

    func setDayMarker(in document: inout TaskDocument) {
        document.prelude.removeAll { $0.hasPrefix(format.dayMarkerPrefix) && $0.hasSuffix(format.dayMarkerSuffix) }
        document.prelude.insert(dayMarker, at: 0)
    }

    // MARK: - Beyond the file

    func backup(_ tasks: [TaskItem], reason: String) async throws {
        try await location.withRoot { root in
            let urls = ([fileURL(root: root)] + separateFiles(root: root).map(\.1)).filter(fileSystem.fileExists)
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
