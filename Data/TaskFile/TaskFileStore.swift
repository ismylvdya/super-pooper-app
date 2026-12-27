import Foundation

/// Markdown task files in `Task Manager`, with one line per task
/// under the section of its planning level (`TaskDocument`), and a JSON file per habit (`HabitFile`), whose days are its
/// lines in Done. Every write reads the file as it is now, changes only the item's own lines and writes it atomically, so
/// what was edited elsewhere stays. A line says whether it is in today's pool and in which section (`TodayPool`); what a
/// line cannot say (today's order and worms) the app keeps, and the habits' lines of today come to the file through
/// `mirror`. The rest of what the store does is in `TaskFileStore+Items`.
actor TaskFileStore: TaskStore {
    struct Snapshot {
        var document: TaskDocument
        var habits: [String: HabitFile]
        var historyIDs: Set<String> = []
        var names: [String: String] = [:]
        let source: [URL: String]
        var original: TaskDocument
        let requiresMigration: Bool
        let hasInlineArchive: Bool

        /// Ids to names of what is open, for the links between items. What lies in Done or the trash is only a line: its
        /// name is free for a new task.
        mutating func indexNames() {
            names = habits.mapValues(\.name)
            document.walk { entry, section, _, _ in
                if let id = entry.id, habits[id] == nil, section != .done, section != .trash { names[id] = entry.name }
            }
        }

        /// Every id a task or a habit goes by, and whether `name` is taken by another item than `except`.
        func isTaken(_ name: String, except id: String? = nil) -> Bool {
            names.contains { $0.key != id && $0.value.isSameNoteName(as: name) }
        }

        func id(ofName name: String) -> String? {
            names.first { $0.value.isSameNoteName(as: name) }?.key
        }
    }

    let location: VaultLocating
    let fileSystem: NoteFileSystem
    let ubiquity: UbiquityService
    let format: TaskFileFormat
    let obsidian: ObsidianConventions
    let backups: BackupService
    let rules: RulesConfig
    let vaultSettings: @Sendable () -> AppSettings.Vault
    let downloadTimeout: TimeInterval
    let downloadPoll: TimeInterval
    /// Today, logically: what has passed moves up to it.
    let today: @Sendable () -> LocalDate
    /// When a logical day starts: a line at 01:00 on the 5th still belongs to the 4th with a 04:00 boundary.
    let boundary: @Sendable () -> LocalTime
    let makeID: @Sendable () -> String
    let lookMemory: DayLookMemory
    let permanentDeletions: PermanentDeletionMemory
    var historyCache: [URL: (modified: Date, text: String, entries: [TaskEntry])] = [:]
    var pendingMarkdownWrite: (url: URL, base: String, written: String)?

    init(location: VaultLocating, fileSystem: NoteFileSystem, ubiquity: UbiquityService, format: TaskFileFormat,
         obsidian: ObsidianConventions, backups: BackupService, rules: RulesConfig,
         vaultSettings: @escaping @Sendable () -> AppSettings.Vault, today: @escaping @Sendable () -> LocalDate,
         boundary: @escaping @Sendable () -> LocalTime = { .midnight }, lookMemory: DayLookMemory,
         makeID: @escaping @Sendable () -> String = { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased() }) {
        self.location = location
        self.fileSystem = fileSystem
        self.ubiquity = ubiquity
        self.format = format
        self.obsidian = obsidian
        self.backups = backups
        self.rules = rules
        self.vaultSettings = vaultSettings
        self.downloadTimeout = rules.vault.downloadTimeoutSeconds
        self.downloadPoll = rules.vault.downloadPollSeconds
        self.today = today
        self.boundary = boundary
        self.makeID = makeID
        self.lookMemory = lookMemory
        permanentDeletions = PermanentDeletionMemory(store: JSONFileStore(directory: backups.directory.deletingLastPathComponent()))
    }

    // MARK: - The files

    func doneURL(root: URL) -> URL {
        fileURL(root: root).deletingLastPathComponent().appendingPathComponent(format.doneFile)
    }

    func archiveURL(root: URL) -> URL {
        fileURL(root: root).deletingLastPathComponent().appendingPathComponent(format.archiveFile)
    }

    func separateFiles(root: URL) -> [(TaskSection, URL)] {
        [(.done, doneURL(root: root)), (.archive, archiveURL(root: root)), (.trash, trashURL(root: root))]
    }

    func trashURL(root: URL) -> URL {
        fileURL(root: root).deletingLastPathComponent().appendingPathComponent(format.trashFile)
    }

    func fileURL(root: URL) -> URL {
        root.appendingPathComponent(format.folder, isDirectory: true).appendingPathComponent(format.file)
    }

    func habitsFolder(root: URL) -> URL {
        root.appendingPathComponent(format.folder, isDirectory: true).appendingPathComponent(format.habitsFolder, isDirectory: true)
    }

    func habitsTrash(root: URL) -> URL {
        habitsFolder(root: root).appendingPathComponent(format.habitsTrashFolder, isDirectory: true)
    }

    /// Reads the file and the habits as they are now. A file iCloud has not brought down yet is waited for: it is never
    /// taken for missing, which would write a new empty one over it.
    func read(root: URL) async throws -> Snapshot {
        let url = fileURL(root: root)
        // A folder chosen by mistake (or the old TaskNotes one) stays as it is: the app makes no folders of its own there.
        guard fileSystem.fileExists(url.deletingLastPathComponent()) else { throw TaskStoreError.folderMissing(format.folder) }
        try await migrateStorageNames(root: root)
        try await ensureDownloaded(url)
        if !fileSystem.fileExists(url) {
            let legacy = url.deletingLastPathComponent().appendingPathComponent(format.legacyFile)
            try await ensureDownloaded(legacy)
            if !fileSystem.fileExists(url), fileSystem.fileExists(legacy) {
                if ubiquity.hasConflicts(legacy) {
                    throw TaskStoreError.versionConflict(legacy.lastPathComponent)
                }
                guard ubiquity.isCurrent(legacy) else { throw TaskStoreError.notDownloaded(legacy.lastPathComponent) }
                _ = try backups.backup([legacy], reason: "task-files")
                try fileSystem.move(legacy, to: url)
                guard fileSystem.isMoved(legacy, to: url) else { throw TaskStoreError.notConfirmed(format.file) }
            }
        }
        let text = try existingText(at: url)
        var source: [URL: String] = [:]
        source[url] = text
        var document = text.map { TaskDocument(text: $0, format: format) } ?? TaskDocument(format: format)
        let done = doneURL(root: root)
        let archives = separateFiles(root: root)
        let hasInlineArchive = document.sections.contains {
            $0.kind.map(TaskSection.separateFiles.contains) == true
                && ($0.groups.contains { $0.title != nil || !$0.entries.isEmpty } || !$0.other.isEmpty)
        }
        for (kind, archive) in archives {
            try await ensureDownloaded(archive)
            if let archived = try existingText(at: archive) {
                source[archive] = archived
                document.takeArchive(kind, of: TaskDocument(text: archived, format: format))
            }
        }
        let cleansCheckboxes = document.recordedDay(format: format) != today()
        var requiresMigration = hasInlineArchive || document.hadTodaySection || (cleansCheckboxes && document.hasInvalidCheckbox)
        if document.hadTodaySection {
            _ = try? backups.backup([url, done].filter(fileSystem.fileExists), reason: "format3")
            document.hadTodaySection = false
        }
        let legacyPoolFiles = source.filter { format.hasLegacyPoolMarks($0.value) }.keys
        if !legacyPoolFiles.isEmpty {
            _ = try? backups.backup(Array(legacyPoolFiles), reason: "poolmarks")
            requiresMigration = true
        }
        let estimates = source.filter { $0.value.contains(format.legacyEstimateMarker) }.keys
        if !estimates.isEmpty {
            _ = try backups.backup(Array(estimates), reason: "remove-estimates")
            requiresMigration = true
        }
        var hasLegacyQuantity = false
        document.walk { entry, section, _, _ in
            if section == .done, entry.quantity != nil, entry.quantityAmount == nil { hasLegacyQuantity = true }
        }
        if hasLegacyQuantity {
            _ = try? backups.backup([url, done].filter(fileSystem.fileExists), reason: "quantity-checkboxes")
            requiresMigration = true
        }

        let habits = try await readHabits(root: root)
        source.merge(habits.source) { _, newer in newer }
        requiresMigration = requiresMigration || text.map { !TaskDocument.hasCurrentIndex($0, format: format) } == true
        let deleted = (try? fileSystem.contents(of: habitsTrash(root: root))) ?? []
        let deletedIDs = deleted.compactMap { url -> String? in
            let name = ICloudPlaceholder.realName(of: url.lastPathComponent) ?? url.lastPathComponent
            guard (name as NSString).pathExtension == "json" else { return nil }
            return (name as NSString).deletingPathExtension
        }
        let folder = habitsFolder(root: root)
        let files = fileSystem.fileExists(folder) ? try fileSystem.contents(of: folder) : []
        var ids = Set(habits.files.keys).union(deletedIDs)
        for url in files {
            let name = ICloudPlaceholder.realName(of: url.lastPathComponent) ?? url.lastPathComponent
            if name.hasSuffix(format.habitHistorySuffix) { ids.insert(String(name.dropLast(format.habitHistorySuffix.count))) }
        }
        let legacyRows = document.historyRows(ids: ids)
        for id in ids.sorted() {
            let history = historyURL(for: id, root: root)
            try await ensureDownloaded(history)
            let name = habits.files[id]?.name ?? id
            guard let cached = try readHistory(history, id: id, name: name) else { continue }
            let (csv, rows) = cached
            source[history] = csv
            requiresMigration = requiresMigration || !HabitHistoryCSV.isCurrent(csv)
            let legacyDays = Set(legacyRows[id, default: []].compactMap(\.completed))
            for row in rows where row.completed.map(legacyDays.contains) != true { document.insert(row, into: .done) }
        }
        requiresMigration = requiresMigration || !legacyRows.isEmpty
            || source[done].map { !$0.components(separatedBy: "\n").contains(format.checkboxFormatMarker) } == true
            || (cleansCheckboxes && source[done].map { TaskDocument(text: $0, format: format).hasInvalidCheckbox } == true)
        if requiresMigration {
            let files = [url, done].filter { source[$0] != nil }
            _ = try backups.backup(files, reason: "markdown-format")
        }
        TaskLineIDs.assign(to: &document, habits: ids, habitNames: habits.files.mapValues(\.name))
        var snapshot = Snapshot(document: document, habits: habits.files, historyIDs: ids, source: source, original: document,
                                requiresMigration: requiresMigration, hasInlineArchive: hasInlineArchive)
        snapshot.indexNames()
        return snapshot
    }

    func oldArchiveURL(for url: URL) -> URL {
        let name = url.lastPathComponent
        let first = name.prefix(1)
        let previous = first == first.uppercased() ? first.lowercased() : first.uppercased()
        return url.deletingLastPathComponent().appendingPathComponent(previous + name.dropFirst())
    }

    private func migrateStorageNames(root: URL) async throws {
        let folder = fileURL(root: root).deletingLastPathComponent()
        let names = Set(try fileSystem.contents(of: folder).map(\.lastPathComponent))
        let markdown = ([fileURL(root: root)] + separateFiles(root: root).map(\.1)).map { (oldArchiveURL(for: $0), $0) }
        let legacyHabits = folder.appendingPathComponent(format.legacyHabitsFolder, isDirectory: true)
        let moves = try (markdown + [(legacyHabits, habitsFolder(root: root))]).compactMap { old, target -> (URL, URL)? in
            let name = old.lastPathComponent
            guard name != target.lastPathComponent,
                  names.contains(name) || names.contains("." + name + ".icloud") else { return nil }
            guard !names.contains(target.lastPathComponent), !names.contains("." + target.lastPathComponent + ".icloud") else {
                throw TaskStoreError.concurrentEdit(target.lastPathComponent)
            }
            return (old, target)
        }
        for (old, target) in moves {
            try await ensureDownloaded(old)
            guard !ubiquity.hasConflicts(old) else { throw TaskStoreError.versionConflict(old.lastPathComponent) }
            guard ubiquity.isCurrent(old) else { throw TaskStoreError.notDownloaded(old.lastPathComponent) }
            let fresh = Set(try fileSystem.contents(of: folder).map(\.lastPathComponent))
            if fresh.contains(target.lastPathComponent), !fresh.contains(old.lastPathComponent) { continue }
            guard fresh.contains(old.lastPathComponent), !fresh.contains(target.lastPathComponent),
                  !fresh.contains("." + target.lastPathComponent + ".icloud") else {
                throw TaskStoreError.concurrentEdit(target.lastPathComponent)
            }
            try fileSystem.move(old, to: target)
            let written = try fileSystem.contents(of: folder).map(\.lastPathComponent)
            guard written.contains(target.lastPathComponent) else { throw TaskStoreError.notConfirmed(target.lastPathComponent) }
        }
    }

    private func existingText(at url: URL) throws -> String? {
        fileSystem.fileExists(url) ? try fileSystem.read(url).text : nil
    }

    private func readHabits(root: URL) async throws -> (files: [String: HabitFile], source: [URL: String]) {
        let folder = habitsFolder(root: root)
        guard fileSystem.fileExists(folder) else { return ([:], [:]) }
        var habits: [String: HabitFile] = [:]
        var source: [URL: String] = [:]
        for url in try fileSystem.contents(of: folder) where url.lastPathComponent.contains(".json") {
            let name = url.lastPathComponent
            let real = folder.appendingPathComponent(ICloudPlaceholder.realName(of: name) ?? name, isDirectory: false)
            try await ensureDownloaded(real)
            let text = try fileSystem.read(real).text
            source[real] = text
            guard let habit = try? JSONDecoder().decode(HabitFile.self, from: Data(text.utf8)) else { continue }
            habits[habit.id] = habit
        }
        return (habits, source)
    }

    /// iCloud may keep a file not brought down as a placeholder beside it (`.name.icloud`) or as a file without its data.
    func ensureDownloaded(_ url: URL) async throws {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        let isHere = { [fileSystem, ubiquity] in !fileSystem.fileExists(placeholder) && ubiquity.isDownloaded(url) }
        guard !isHere() else { return }
        try? ubiquity.startDownloading(url)
        let deadline = Date().addingTimeInterval(downloadTimeout)
        while !isHere() {
            guard Date() < deadline else { throw TaskStoreError.notDownloaded(url.lastPathComponent) }
            try await Task.sleep(for: .seconds(downloadPoll))
        }
    }

    // MARK: - Reading

    func load() async throws -> VaultScanResult {
        try await location.withRoot { root in
            let remembered = pendingMarkdownWrite
            var snapshot: Snapshot
            do {
                snapshot = try await read(root: root)
            } catch TaskStoreError.notDownloaded(let file) {
                return VaultScanResult(tasks: [], fileProblems: [.notDownloaded(file: file)], conflicted: [])
            } catch TaskStoreError.versionConflict(let file) {
                return VaultScanResult(tasks: [], fileProblems: [], conflicted: [file])
            } catch TaskStoreError.folderMissing(let folder) {
                return VaultScanResult(tasks: [], fileProblems: [.tasksFolderMissing(folder)], conflicted: [])
            }
            var conflicts = conflictedFiles(root: root, snapshot: snapshot)
            if resolveMarkdownConflicts(conflicts, snapshot: snapshot, root: root) {
                snapshot = try await read(root: root)
                conflicts = conflictedFiles(root: root, snapshot: snapshot)
            }
            if conflicts.isEmpty {
                if let remembered, remembered.url == fileURL(root: root),
                   let pending = pendingMarkdownWrite, pending.url == remembered.url, pending.written == remembered.written,
                   snapshot.source[pending.url] != pending.written {
                    pendingMarkdownWrite = nil
                }
                do {
                    if try await migrateHabitSettings(snapshot, root: root) {
                        snapshot = try await read(root: root)
                    }
                    try await migrateRetiredLists(&snapshot, root: root)
                    makeListsProjects(&snapshot, root: root)
                    _ = normalize(&snapshot)
                    let updatesMarkdown = snapshot.requiresMigration || snapshot.document != snapshot.original
                    if updatesMarkdown { try await write(snapshot.document, basedOn: snapshot, root: root) }
                    if updatesMarkdown { snapshot = try await read(root: root) }
                } catch TaskStoreError.staleWrite {
                    snapshot = try await read(root: root)
                } catch TaskStoreError.versionConflict {
                    snapshot = try await read(root: root)
                } catch TaskStoreError.notDownloaded {
                    snapshot = try await read(root: root)
                }
                conflicts = conflictedFiles(root: root, snapshot: snapshot)
            }
            snapshot.indexNames()
            return VaultScanResult(tasks: items(of: snapshot), fileProblems: [], conflicted: conflicts)
        }
    }

    /// An older file's own lists become projects, once, with a backup of the file as it was (`makeHeadingsProjects`).
    private func makeListsProjects(_ snapshot: inout Snapshot, root: URL) {
        let before = snapshot
        var document = snapshot.document
        guard document.makeHeadingsProjects(isTaken: { before.isTaken($0) }) else { return }
        let files = [fileURL(root: root), doneURL(root: root)].filter(fileSystem.fileExists)
        _ = try? backups.backup(files, reason: "projects")
        snapshot.document = document
    }

    /// Tasks and habits as the app knows them: what is put away in Done or the trash is left out. Each takes the place of
    /// its line among the file's lines (`storeOrder`), a habit that of its open line: the pool's order (D-180).
    func items(of snapshot: Snapshot) -> [TaskItem] {
        var tasks: [TaskItem] = []
        var habitLines: [String: Int] = [:]
        var place = 0
        snapshot.document.walk { entry, section, parent, index in
            guard section != .done, section != .trash, let id = entry.id else { return }
            place += 1
            guard snapshot.habits[id] == nil else {
                if entry.completed == nil, habitLines[id] == nil { habitLines[id] = place }
                return
            }
            var task = item(entry, in: section, parent: parent, index: index, snapshot: snapshot)
            task.storeOrder = place
            tasks.append(task)
        }
        return tasks + snapshot.habits.values.map { file in
            var habit = habit(of: file, snapshot: snapshot)
            habit.storeOrder = habitLines[file.id]
            return habit
        }
    }

    /// The place of the open line of `id` among the file's lines, as `items` counts them.
    func storeOrder(of id: String, in snapshot: Snapshot) -> Int? {
        var place = 0
        var found: Int?
        snapshot.document.walk { entry, section, _, _ in
            guard found == nil, section != .done, section != .trash, let own = entry.id else { return }
            place += 1
            if own == id, entry.completed == nil { found = place }
        }
        return found
    }

    func item(_ entry: TaskEntry, in section: TaskSection, parent: TaskEntry?, index: Int, snapshot: Snapshot) -> TaskItem {
        let parentName = parent?.name ?? entry.parent.flatMap { snapshot.names[$0] }
        return entry.item(in: section, parentName: parentName, order: parent == nil ? nil : index, follows: parent.flatMap(logicalDay(of:)), format: format)
    }

    func habit(of file: HabitFile, snapshot: Snapshot) -> TaskItem {
        var records = snapshot.document.habitRecords(of: file.id, tracksQuantity: file.options.quantityTracking != nil)
        let line = snapshot.document.openLine(of: file.id)
        if let line, let liveDay = logicalDay(of: line), liveDay == today() {
            switch line.habitResultBox {
            case .open: break
            case .started:
                if file.options.quantityTracking != nil { records.quantities[liveDay] = .partial }
                else { records.marks[liveDay] = .partial }
            case .done:
                if let amount = line.quantityAmount, file.options.quantityTracking != nil { records.quantities[liveDay] = .amount(amount) }
                else if file.options.quantityTracking == nil { records.marks[liveDay] = .done }
                else { records.quantities[liveDay] = .amount(HabitQuantity.minimum) }
            case .twice: records.marks[liveDay] = .twice
            }
        }
        var item = file.item(parentName: file.parent.flatMap { snapshot.names[$0] }, marks: records.marks, quantities: records.quantities)
        if let line, let id = line.id, let location = place(of: id, in: snapshot.document) {
            item.projects = (location.parentEntry?.name ?? line.parent.flatMap { snapshot.names[$0] }).map { [$0] } ?? []
            item.subtaskOrder = location.parentEntry == nil ? nil : location.index
            item.poolSection = line.poolSection
            item.isInTodayPool = line.inTodayPool
        }
        item.isOverdue = line?.isOverdue == true && line.map(logicalDay(of:)) == today()
        item.nextLine = line?.date.map { TaskDue(day: $0, time: line?.time) }
        return item
    }

    /// What a day's turn or a hand in Obsidian leaves to tidy: a habit's line ticked in Next actions is its mark, a habit's
    /// line carries no tag of the pool, and a file about another day has its day turned (`turnDay`). True when something
    /// changed.
    func normalize(_ snapshot: inout Snapshot) -> Bool {
        let before = snapshot.document
        let day = today()
        let habits = Set(snapshot.habits.keys)
        let previousDay = snapshot.document.recordedDay(format: format)
        var live: [TaskEntry] = []
        snapshot.document.walk { entry, section, _, _ in
            if let id = entry.id, habits.contains(id), section != .done, section != .trash, section != .archive, entry.completed == nil { live.append(entry) }
        }
        for line in live {
            guard let id = line.id, let file = snapshot.habits[id] else { continue }
            if let previousDay = previousDay ?? line.date, previousDay < day, line.box != .open {
                if file.options.quantityTracking != nil {
                    let quantity: HabitQuantityEntry? = line.quantityAmount.map(HabitQuantityEntry.amount)
                        ?? (line.habitResultBox == .started ? .partial : nil)
                    if let quantity { snapshot.document.setQuantity(quantity, on: previousDay, habit: id, name: file.name) }
                    else if line.box == .done { snapshot.document.setQuantity(.amount(HabitQuantity.minimum), on: previousDay, habit: id, name: file.name) }
                } else {
                    let mark: HabitMark = line.box == .twice ? .twice : line.box == .done ? .done : .partial
                    snapshot.document.setMark(mark, on: previousDay, habit: id, name: file.name)
                }
                snapshot.document.update(id: id) { $0.box = .open; $0.quantity = nil }
            } else if line.box != .open, logicalDay(of: line) != day {
                snapshot.document.update(id: id) { line in
                    line.date = day
                    line.time = nil
                    line.zone = nil
                    line.alarm = nil
                }
            }

            let legacy = snapshot.document.habitRecords(of: id, tracksQuantity: file.options.quantityTracking != nil)
            if let quantity = legacy.quantities[day] {
                recordHabit(quantity.mark, quantity: quantity, tracksQuantity: true, day: day, file: file, snapshot: &snapshot)
            } else if let mark = legacy.marks[day], file.options.quantityTracking == nil {
                recordHabit(mark, day: day, file: file, snapshot: &snapshot)
            }
        }
        if !snapshot.document.prelude.contains(dayMarker) {
            gatherSubtasks(&snapshot.document, habits: habits, newDay: true)
            turnDay(&snapshot, to: day)
            setDayMarker(in: &snapshot.document)
        }
        advanceDeadlines(in: &snapshot, to: day)
        snapshot.document.forEachOpenLine { entry, _ in
            guard entry.inTodayPool, let date = logicalDay(of: entry), date != day || entry.time != nil else { return }
            entry.inTodayPool = false
            entry.poolSection = nil
        }
        gatherSubtasks(&snapshot.document, habits: habits)
        var checked: [String] = []
        snapshot.document.walk { entry, section, _, _ in
            if section != .done, section != .archive, section != .trash, let id = entry.id,
               snapshot.habits[id] == nil, entry.isChecked { checked.append(id) }
        }
        for id in checked { completeCheckedSubtree(of: id, in: &snapshot) }
        carryMissedHabits(&snapshot, to: day)
        return snapshot.document != before
    }

    /// The logical day a line stands on.
    func logicalDay(of entry: TaskEntry) -> LocalDate? {
        entry.date.map { TaskDue(day: $0, time: entry.time).logicalDay(boundary: boundary()) }
    }

    /// A new day (the file's day marker names another one, or none): every task leaves today's pool and the sections
    /// that do not last (`format.pool.lastingSections`), and the day's turn puts back in the pool what is due
    /// (`TodayPool.dayTurn`). A date that has passed stays — it is a deadline — and its line is marked overdue; the
    /// time it was meant for has passed with its day, so it goes (with its zone and its notification).
    private func turnDay(_ snapshot: inout Snapshot, to day: LocalDate) {
        let habits = Set(snapshot.habits.keys)
        let lasting = Set(format.pool.lastingSections)
        var alreadyPooled: Set<String> = []
        snapshot.document.walk { entry, section, parent, _ in
            if section == .soon, parent == nil, entry.inTodayPool, let id = entry.id { alreadyPooled.insert(id) }
        }
        snapshot.document.forEachOpenLine { entry, section in
            guard !(entry.id.map(habits.contains) ?? false), section != .archive else { return }
            entry.inTodayPool = false
            if let word = entry.poolSection, !lasting.contains(word) { entry.poolSection = nil }
            guard !entry.isChecked, let date = logicalDay(of: entry), date < day else { return }
            entry.isOverdue = true
            entry.date = date
            entry.time = nil
            entry.zone = nil
            entry.alarm = nil
        }
        snapshot.indexNames()
        let items = items(of: snapshot)
        let due = TodayPool.dayTurn(items, today: day, boundary: boundary())
        for item in items.reversed() where due.contains(item.name) {
            let id = item.id.value
            snapshot.document.update(id: id) { $0.inTodayPool = true }
            guard let place = place(of: id, in: snapshot.document),
                  place.section != .soon || place.parent == nil && !alreadyPooled.contains(id),
                  var taken = snapshot.document.remove(where: { $0.id == id })?.entry else { continue }
            taken.parent = place.parent ?? place.tag
            snapshot.document.insert(taken, into: .soon, atTop: true)
        }
        var staleParentTags: [String] = []
        snapshot.document.walk { entry, _, parent, _ in
            if parent != nil, entry.parent != nil, let id = entry.id { staleParentTags.append(id) }
        }
        for id in staleParentTags { snapshot.document.update(id: id) { $0.parent = nil } }
        // What the review planned yesterday kept out of today has stayed out: its mark goes.
        advanceDeadlines(in: &snapshot, to: day)
        snapshot.document.forEachOpenLine { entry, _ in entry.notTomorrow = false }
    }

    private func advanceDeadlines(in snapshot: inout Snapshot, to day: LocalDate) {
        var due: [(id: String, section: TaskSection, parent: String?)] = []
        snapshot.document.walk { entry, section, parent, _ in
            guard section == .halfYear || section == .someday, let id = entry.id, snapshot.habits[id] == nil,
                  !entry.isChecked, let date = logicalDay(of: entry), date <= day else { return }
            due.append((id, section, parent?.id ?? entry.parent))
        }
        let moving = Set(due.map(\.id))
        for row in due.reversed() where row.parent.map(moving.contains) != true {
            guard var entry = snapshot.document.remove(in: row.section, where: { $0.id == row.id })?.entry else { continue }
            entry.parent = row.parent
            entry.inTodayPool = logicalDay(of: entry) == day && entry.time == nil && !entry.notTomorrow && !entry.showsAsProject
            if let parent = row.parent, self.place(of: parent, in: snapshot.document)?.section == .soon,
               snapshot.document.insert(entry, under: parent, at: 0) { continue }
            snapshot.document.insert(entry, into: .soon, atTop: true)
        }
    }

    nonisolated func nameProblem(in name: String) -> NoteNameProblem? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        if name != name.trimmingCharacters(in: .whitespacesAndNewlines) { return .spacesAround }
        if let marker = (format.markers.all + [format.pool.marker, format.legacyEstimateMarker]).first(where: name.contains), let symbol = marker.first { return .forbidden(symbol) }
        return name.first(where: \.isNewline).map(NoteNameProblem.forbidden)
    }
}
