import Foundation
import Testing
@testable import SuperPooperApp

/// The one file of tasks and the habits' JSON files, written and read back in a folder of their own.
@Suite("Task file store")
struct TaskFileStoreTests {
    private let folder: URL
    private let format = TestConfig.decode(TaskFileFormat.self, TaskFileFormat.fileName)
    private let today = LocalDate("2026-10-21")

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(format.folder), withIntermediateDirectories: true)
    }

    private func store(today day: LocalDate? = nil, ubiquity: FakeUbiquityService = FakeUbiquityService()) -> TaskFileStore {
        let day = day ?? today
        let fileSystem = CoordinatedFileSystem()
        let backups = BackupService(directory: folder.appendingPathComponent("Backups"), keepCount: 2, fileSystem: fileSystem,
                                    clock: { Date() }, calendar: FixedCalendar(current: TestCalendar.calendar))
        let counter = Counter()
        return TaskFileStore(location: FixedVaultLocation(url: folder), fileSystem: fileSystem, ubiquity: ubiquity, format: format,
                             obsidian: TestConfig.obsidian, backups: backups, rules: TestConfig.rules,
                             vaultSettings: { TestConfig.defaults.vault }, today: { day },
                             lookMemory: JSONDayLookMemory(store: JSONFileStore(directory: folder.appendingPathComponent("Memory"))),
                             makeID: { counter.next() })
    }

    private var file: URL { folder.appendingPathComponent(format.folder).appendingPathComponent(format.file) }
    private var doneFile: URL { file.deletingLastPathComponent().appendingPathComponent(format.doneFile) }
    private var archiveFile: URL { file.deletingLastPathComponent().appendingPathComponent(format.archiveFile) }
    /// The tasks file and its separate lists.
    private func text() throws -> String {
        let finished = (try? String(contentsOf: doneFile, encoding: .utf8)) ?? ""
        let trash = (try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent(format.trashFile), encoding: .utf8)) ?? ""
        let archive = (try? String(contentsOf: archiveFile, encoding: .utf8)) ?? ""
        return try String(contentsOf: file, encoding: .utf8) + finished + archive + trash
    }

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }


    @Test func legacyVaultMovesTrashOutAndAddsArchiveLinks() async throws {
        let manager = file.deletingLastPathComponent()
        let legacy = manager.appendingPathComponent(format.legacyFile)
        try "## Next actions\n- [ ] Open\n## Trash\n- [ ] Old 🗑️ 2026-10-21\n".write(to: legacy, atomically: true, encoding: .utf8)
        let store = store()

        #expect(try await store.load().tasks.map(\.name) == ["Open"])
        #expect(try await store.load().tasks.map(\.name) == ["Open"])
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        let active = try String(contentsOf: file, encoding: .utf8)
        #expect(!active.contains("## Trash"))
        #expect(active.hasSuffix(doneLink))
        #expect(!active.contains("Old") && !FileManager.default.fileExists(atPath: manager.appendingPathComponent(format.trashFile).path))
    }


    @Test func libraryFilesMigrateToCanonicalNamesWithoutLosingTasks() async throws {
        let repository = store()
        try write("## Next actions\n- [ ] Current\n")
        let folder = file.deletingLastPathComponent()
        for (name, text) in [
            ("done.md", "## Done\n- [x] Finished ✅ 2026-10-20\n"),
            ("Archive.md", "## Archive\n- [ ] Filed away\n"),
            ("Trash.md", "## Trash\n- [ ] Deleted\n"),
        ] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }

        _ = try await repository.load()
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(names.contains(format.doneFile) && names.isDisjoint(with: ["archive.md", "trash.md"]))
        #expect(names.isDisjoint(with: ["done.md", "Archive.md", "Trash.md"]))
        #expect(try await repository.filedTasks().map(\.name) == ["Finished"])
        #expect(Set(try await repository.load().tasks.map(\.name)) == ["Current", "Filed away"])
        #expect(!(try text()).contains("Deleted"))
    }

    @Test func plainSyncLeavesManualMarkdownBytesAlone() async throws {
        let repository = store()
        try write("## Next actions\n- [ ] Original\n")
        _ = try await repository.load()
        let tidy = try String(contentsOf: file, encoding: .utf8)
        let manual = tidy.replacingOccurrences(of: "- [ ] Original", with: "- [ ] Original\n\n- [ ] From Obsidian")
        try write(manual)

        let scan = try await repository.load()

        #expect(scan.tasks.map(\.name) == ["Original", "From Obsidian"])
        #expect(try String(contentsOf: file, encoding: .utf8) == manual)
    }

    @Test func cloudConflictKeepsANewLocalTaskMissingFromMarkdownAndTrash() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        try write("## Next actions\n- [ ] First\n")
        _ = try await repository.load()
        let markdown = try String(contentsOf: file, encoding: .utf8)
        _ = try await repository.create(draft(), named: "Restore me")
        let fuller = try String(contentsOf: file, encoding: .utf8)
        try write(markdown)
        cloud.conflict(format.file, versions: [fuller])

        let scan = try await repository.load()
        #expect(scan.conflicted.isEmpty)
        #expect(Set(scan.tasks.map(\.name)) == ["First", "Restore me"])
        #expect(try String(contentsOf: file, encoding: .utf8) == fuller)
    }

    @Test func cloudConflictDoesNotRestoreADeletedTask() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        try write("## Next actions\n- [ ] First\n- [ ] Deleted\n")
        let initial = try await repository.load()
        let deleted = try #require(initial.tasks.first { $0.name == "Deleted" })
        let before = try String(contentsOf: file, encoding: .utf8)
        _ = try await repository.delete(deleted)
        cloud.conflict(format.file, versions: [before])

        let scan = try await repository.load()
        #expect(scan.conflicted.isEmpty)
        #expect(!scan.tasks.contains { $0.name == "Deleted" })
    }

    @Test func anOldCloudCopyCannotBringBackADeletedTask() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        let task = try await repository.create(draft(), named: "Permanently deleted")
        let old = try String(contentsOf: file, encoding: .utf8)
        _ = try await repository.delete(task)
        let reopened = store(ubiquity: cloud)
        cloud.conflict(format.file, versions: [old])
        #expect(try await reopened.load().tasks.isEmpty)
        let recreated = try await reopened.create(draft(), named: task.name)
        #expect(recreated.name == task.name)
    }

    @Test func cloudConflictRebasesAKnownLocalEditOnTheMarkdownCopy() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        try write("## Next actions\n- [ ] First\n- [ ] Second\n")
        let scan = try await repository.load()
        let task = try #require(scan.tasks.first { $0.name == "First" })
        let base = try String(contentsOf: file, encoding: .utf8)
        _ = try await repository.setText("From iPhone", of: task, basedOn: "")
        let local = try String(contentsOf: file, encoding: .utf8)
        let markdown = base.replacingOccurrences(of: "- [ ] Second", with: "- [ ] Second\n- [ ] From Obsidian")
        try write(markdown)
        cloud.conflict(format.file, versions: [local])

        let resolved = try await repository.load()
        #expect(resolved.conflicted.isEmpty)
        #expect(resolved.tasks.map(\.name) == ["First", "Second", "From Obsidian"])
        #expect(try await repository.text(of: task) == "From iPhone")
    }

    @Test func cloudConflictPreservesBothVersionsUntilReviewed() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        let current = "## Next actions\n- [ ] From Obsidian\n"
        let other = "## Next actions\n- [ ] From iPhone\n"
        let resolution = current + "- [ ] From iPhone\n"
        try write(current)
        cloud.conflict(format.file, versions: [other])

        let scan = try await repository.load()
        #expect(scan.conflicted == [format.file])
        #expect(try String(contentsOf: file, encoding: .utf8) == current)
        await #expect(throws: TaskStoreError.versionConflict(format.file)) {
            try await repository.create(draft(), named: "Another task")
        }

        let reviewed = try await repository.versions(of: format.file)
        let latest = current + "- [ ] Third change\n"
        try write(latest)
        await #expect(throws: TaskStoreError.concurrentEdit(format.file)) {
            try await repository.resolve(format.file, text: resolution, basedOn: reviewed)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == latest)
        let revised = try await repository.versions(of: format.file)
        try await repository.resolve(format.file, text: latest + "- [ ] From iPhone\n", basedOn: revised)
        let resolved = try await repository.load()
        #expect(resolved.conflicted.isEmpty)
        #expect(Set(resolved.tasks.map(\.name)) == ["From Obsidian", "From iPhone", "Third change"])
        let backups = try CoordinatedFileSystem().listFiles(in: folder.appendingPathComponent("Backups"))
        #expect(try Set(backups.map { try String(contentsOf: $0, encoding: .utf8) }).isSuperset(of: [latest, other]))
    }

    @Test func anArchiveConflictCanBeReviewedBeforeTheCurrentFileExists() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        try write("## Next actions\n- [ ] Open\n")
        let archive = "## Done\n- [x] From iPhone ✅ 2026-10-20\n"
        cloud.conflict(format.doneFile, versions: [archive])

        let versions = try await repository.versions(of: format.doneFile)
        #expect(versions.map(\.contents) == [.missing, .text(archive)])
        #expect(NoteVersion.canResolve(versions))
        try await repository.resolve(format.doneFile, text: archive, basedOn: versions)
        #expect(try String(contentsOf: doneFile, encoding: .utf8) == archive)
    }

    @Test func aMissingConflictCopyBlocksResolutionButLeavesTheCurrentTextReadable() async throws {
        let cloud = FakeUbiquityService()
        let repository = store(ubiquity: cloud)
        let original = "## Next actions\n- [ ] Open\n"
        try write(original)
        cloud.unreadableConflict(format.file)

        let versions = try await repository.versions(of: format.file)
        #expect(versions.map(\.contents) == [.text(original), .unavailable])
        #expect(!NoteVersion.canResolve(versions))
        await #expect(throws: TaskStoreError.concurrentEdit(format.file)) {
            try await repository.resolve(format.file, text: "Replacement", basedOn: versions)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
    }

    @Test func updatingTheSameDateDoesNotOverwriteObsidian() async throws {
        let repository = store()
        try write("## Next actions\n- [ ] A 📅 2026-10-22\n")
        let task = try #require(try await repository.load().tasks.first)
        let current = try String(contentsOf: file, encoding: .utf8)
        let changed = current.replacingOccurrences(of: "📅 2026-10-22", with: "📅 2026-10-23")
        try write(changed)

        await #expect(throws: TaskStoreError.concurrentEdit("A")) {
            try await repository.apply([.due(TaskDue(day: LocalDate("2026-10-24"), time: nil))], to: task)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == changed)
    }

    @Test func descriptionKeepsSavingAfterATrailingNewlineWasNormalized() async throws {
        let repository = store()
        try write("## Next actions\n- [ ] A\n")
        let task = try #require(try await repository.load().tasks.first)
        let first = try await repository.setText("First line\n", of: task, basedOn: "")
        #expect(try await repository.text(of: task) == "First line")

        _ = try await repository.setText("First line\nNext line", of: task, basedOn: first.savedText)
        #expect(try await repository.text(of: task) == "First line\nNext line")
    }

    @Test func aConcurrentDescriptionChangeIsStillPreserved() async throws {
        let repository = store()
        try write("## Next actions\n- [ ] A\n    Original\n")
        let task = try #require(try await repository.load().tasks.first)

        _ = try await repository.setText("From Obsidian", of: task, basedOn: "Original")
        await #expect(throws: TaskStoreError.concurrentEdit("A")) {
            try await repository.setText("From iPhone", of: task, basedOn: "Original\n")
        }
        #expect(try await repository.text(of: task) == "From Obsidian")
    }

    private let archiveLinks = "%% SuperPooper index %%\n## [[Done]]  \n## [[archive]]  \n## [[trash]]  \n%% End SuperPooper index %%\n"

    @Test func syncReplacesTheOldTreeAndKeepsOneFooter() async throws {
        let store = store()
        try write("""
        \(format.formatMarker)
        %% SuperPooper index %%
        └── [[Settings.json]]
        %% End SuperPooper index %%
        Intro

        ## Next actions
        - [ ] Open
            Description

        ## My section
        My text

        """ + archiveLinks)
        let result = try await store.load()
        #expect(result.tasks.map(\.name) == ["Open"])
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.hasSuffix(doneLink))
        #expect(!saved.contains("Settings.json"))
        #expect(saved.contains("Intro") && saved.contains("    Description") && saved.contains("## My section\nMy text"))
        #expect(saved.components(separatedBy: "%% SuperPooper index %%").count == 2)

        _ = try await store.load()
        #expect(try String(contentsOf: file, encoding: .utf8) == saved)
    }

    private let doneLink = "%% SuperPooper index %%\n## [[Done]]  \n%% End SuperPooper index %%\n"

    private func history(of habit: TaskItem) throws -> String {
        let folder = file.deletingLastPathComponent().appendingPathComponent(format.habitsFolder)
        let csv = folder.appendingPathComponent(habit.id.value + format.habitHistorySuffix)
        return try String(contentsOf: csv, encoding: .utf8)
    }

    private func draft(_ changes: [TaskEdit] = []) -> NoteDraft { NoteDraft(status: .thisWeek, changes: changes) }

    @Test func aLegacyEstimateIsRemovedWithoutBecomingPartOfTheName() async throws {
        let store = store()
        try write("## Next actions\n- [ ] Old ⏳ 25\n")
        #expect(try await store.load().tasks.first?.name == "Old")
        let updated = try text()
        #expect(updated.contains("- [ ] Old") && !updated.contains("⏳"))
    }

    @Test func taskPlacementsRoundTripThroughMarkdown() async throws {
        let repository = store()
        let context = TestCalendar.context()
        let time = LocalTime("15:00")
        let moment = context.date(today, time)
        var task = try await repository.create(NoteDraft(status: .someday), named: "Placement")
        let edits = TaskPlacementMove.changes(for: task, to: .pool(today, sectionTag: "evening"),
                                              fromScheduled: false, context: context)
        task = try await repository.apply(edits, to: task).task
        #expect(try text().contains("#### Evening\n- [ ] Placement"))
        #expect(task.status == .thisWeek && task.isInTodayPool && task.poolSection == "evening")

        task = try await repository.apply(TaskPlacementMove.changes(for: task, to: .scheduled(moment),
                                                                   fromScheduled: false, context: context), to: task).task
        #expect(task.due == TaskDue(day: today, time: time) && !task.isInTodayPool && task.poolSection == nil)
        #expect(try text().contains("Placement \(format.markers.date) \(today) \(format.markers.time) 15:00"))

        let back = TaskPlacementMove.changes(for: task, to: .list(.halfYear), fromScheduled: true, context: context)
        task = try await repository.apply(back, to: task).task
        #expect(task.status == .halfYear && task.due == nil && !task.isInTodayPool && task.poolSection == nil)
        #expect(try await repository.load().tasks.first?.status == .halfYear)
    }

    @Test func aLineRoundTripsWithEveryField() {
        let line = "- [/] Call the doctor: urgent 📅 2026-11-04 ⏰ 14:00 🌐 Asia/Tokyo ⏳ 60 ⚠️ ❤️ 🆔 a1"
        let entry = TaskEntry(line: line, format: format)
        #expect(entry?.name == "Call the doctor: urgent" && entry?.box == .started && entry?.isHigh == true && entry?.feel == .pleasant)
        #expect(entry?.date == LocalDate("2026-11-04") && entry?.time == LocalTime("14:00") && entry?.zone == "Asia/Tokyo")
        #expect(entry?.line(format: format) == line.replacingOccurrences(of: " ⏳ 60", with: ""))
    }

    @Test func returningToTodayUsesTheFrontOfDayAndTimedAndPastMoveToNextActions() async throws {
        let yesterday = today.adding(days: -1)
        try write("""
        %% day \(yesterday) %%
        ## Next actions
        ### Today Pool
        #### Day
        - [ ] Existing
        ### Not Today
        - [ ] Set aside 🏊 not_tomorrow_pool
        ## Soon
        - [ ] Timed 📅 \(today) 🕐 10:00
        ## Someday
        - [ ] Overdue 📅 \(yesterday)
        """)
        let store = store()
        let loaded = try await store.load().tasks
        #expect(loaded.first { $0.name == "Timed" }?.status == .thisWeek)
        #expect(loaded.first { $0.name == "Overdue" }?.status == .thisWeek)
        let setAside = try #require(loaded.first { $0.name == "Set aside" })
        _ = try await store.apply([.inTodayPool(true), .poolSection(nil)], to: setAside)
        #expect(try text().contains("#### Day\n- [ ] Set aside\n- [ ] Existing"))
    }

    @Test func undoRestoresDeletedHabitSettingsAndHistoryFromTheOneSlot() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        _ = try await store.apply([.mark(.twice, on: today.adding(days: -1))], to: habit)
        let csv = try history(of: habit)
        let saved = try #require(try await store.delete(habit))
        #expect(try await store.load().tasks.isEmpty)
        let settings = doneFile.deletingLastPathComponent().appendingPathComponent(format.habitsFolder)
        #expect(!FileManager.default.fileExists(atPath: settings.appendingPathComponent(habit.id.value + ".json").path))
        #expect(!FileManager.default.fileExists(atPath: settings.appendingPathComponent(habit.id.value + format.habitHistorySuffix).path))
        let reopened = self.store()
        #expect(try await reopened.notes().map(\.id) == [saved.id])
        #expect(try await reopened.restore(saved) == habit.name)
        #expect(try history(of: habit) == csv)
        #expect(try await reopened.load().tasks.first?.dayMark(on: today.adding(days: -1)) == .twice)
    }

    @Test func filedFamilyMovesAcrossDatesAndItsChildCanLeaveTheTree() async throws {
        let yesterday = today.adding(days: -1)
        try """
        ## Done
        ### \(today)
        - [x] Parent
            - [x] Child
        ### \(yesterday)
        - [x] Earlier
        """.write(to: doneFile, atomically: true, encoding: .utf8)
        let store = store()
        let rows = try await store.filedTasks()
        let parent = try #require(rows.first { $0.name == "Parent" })
        let child = try #require(rows.first { $0.name == "Child" })
        let earlier = try #require(rows.first { $0.name == "Earlier" })
        #expect(child.filedDepth == 1 && child.filedParentID == parent.id)
        let moved = try await store.arrangeFiled([.init(day: yesterday, entries: [earlier.id, parent.id, child.id])], nesting: nil)
        #expect(moved.map(\.name) == ["Earlier", "Parent", "Child"])
        #expect(moved.allSatisfy { $0.completedDate == yesterday })
        let movedChild = try #require(moved.last)
        let unnested = try await store.arrangeFiled([.init(day: today, entries: [movedChild.id])],
                                                    nesting: .init(entry: movedChild.id, parent: nil, index: 0))
        #expect(unnested.first { $0.name == "Child" }?.filedDepth == 0)
        #expect(try text().contains("### \(today)\n- [x] Child\n"))
    }

    @Test func cleansUnknownCheckboxesAtDayTurnAndTreatsNumbersAsChecked() async throws {
        try write("""
        \(format.formatMarker)
        \(format.checkboxFormatMarker)
        %% day \(today.adding(days: -1)) %%
        ## Next actions
        - [q] Unknown
        - [/] Partial
        - [0] Zero
        - [15] Quantity
        - [t] Twice
        """)
        let loaded = try await store().load().tasks
        let statuses = Dictionary(uniqueKeysWithValues: loaded.map { ($0.name, $0.status) })
        #expect(statuses["Unknown"] == .thisWeek && statuses["Partial"] == .thisWeek && statuses["Zero"] == .thisWeek)
        #expect(statuses["Quantity"] == .done && statuses["Twice"] == .done)
        let written = try text()
        #expect(written.contains("- [ ] Unknown") && written.contains("- [ ] Zero"))
    }

    @Test func aMarkerInsideANameStaysInTheName() {
        #expect(TaskEntry(line: "- [ ] ⚠️ fire drill 🆔 a1", format: format)?.name == "⚠️ fire drill")
        #expect(TaskEntry(line: "just text", format: format) == nil)
    }

    @Test func theFileKeepsWhatIsNotItsOwnAndTheSubtasksAndTexts() {
        let text = """
        intro line

        ## Next actions
        - [ ] Parent 🆔 p
            first line

            second line
            - [ ] Child 🆔 c
        ## My own
        anything at all
        - [ ] not a task of ours

        """
        let document = TaskDocument(text: text, format: format)
        let parent = document.entry(id: "p")
        #expect(document.prelude == ["intro line"])
        #expect(parent?.note == ["first line", "", "second line"] && parent?.children.map(\.name) == ["Child"])
        #expect(document.sections.first { $0.title == "My own" }?.other.contains("- [ ] not a task of ours") == true)
        let again = TaskDocument(text: (document.tasksText(format: format) + document.archiveText(in: .done, format: format)), format: format)
        #expect(again.entry(id: "p") == parent)
        #expect(again.prelude == document.prelude)
        #expect(again.sections.first { $0.title == "My own" }?.other == document.sections.first { $0.title == "My own" }?.other)
    }

    /// Every new task of this week stands in Next actions; one dated today is in today's pool.
    @Test func aNewTaskStandsInNextActionsAndTodaysInThePool() async throws {
        let store = store()
        let now = try await store.create(draft([.due(TaskDue(day: today))]), named: "Today's")
        let later = try await store.create(draft([.due(TaskDue(day: LocalDate("2026-10-25")))]), named: "Later")
        #expect(now.status == .thisWeek && later.status == .thisWeek && now.isInTodayPool && !later.isInTodayPool)
        let document = TaskDocument(text: try text(), format: format)
        #expect(document.sections.first { $0.kind == .soon }?.groups[0].entries.map(\.name) == ["Today's", "Later"])
    }

    @Test func aTaskMovesBetweenSectionsByStatusWithItsTextAndSubtask() async throws {
        let store = store()
        var parent = try await store.create(NoteDraft(status: .thisWeek), named: "Parent")
        _ = try await store.setText("words", of: parent)
        _ = try await store.create(NoteDraft.subtask(of: "Parent"), named: "Child")
        parent = try await store.apply([.status(.someday)], to: parent).task
        #expect(parent.status == .someday)
        let loaded = try await store.load().tasks
        #expect(loaded.first { $0.name == "Child" }?.projects == ["Parent"])
        #expect(loaded.first { $0.name == "Child" }?.status == .someday, "a line goes with its parent")
        #expect(try await store.text(of: parent) == "words")
    }

    /// A passed date stays (a deadline): the line is marked overdue and in today's pool, and its time has gone with its day.
    @Test func aDayLaterAPassedDateStaysWithoutItsTime() async throws {
        let first = store()
        _ = try await first.create(draft([.due(TaskDue(day: LocalDate("2026-10-22"), time: LocalTime("14:00")))]), named: "Dentist")
        let later = store(today: LocalDate("2026-10-24"))
        let task = try #require(try await later.load().tasks.first)
        #expect(task.due == TaskDue(day: LocalDate("2026-10-22")) && task.isOverdue && !task.isInTodayPool)
        #expect(TaskDocument(text: try text(), format: format).sections.first { $0.kind == .soon }?.groups[0].entries.first?.name == "Dentist")
    }

    @Test func doneGoesToTheTopOfDoneAndBack() async throws {
        let store = store()
        let task = try await store.create(draft(), named: "Milk")
        let done = try await store.apply([.complete(on: today)], to: task).task
        #expect(done.status == .done)
        let filed = try await store.fileAway(done)
        #expect(try await store.load().tasks.isEmpty)
        #expect(try await store.filedTasks().map(\.name) == ["Milk"])
        let back = try await store.unfile(filed)
        #expect(back.status == .thisWeek && back.completedDate == nil)
        #expect(try await store.load().tasks.map(\.name) == ["Milk"])
    }

    @Test func aHabitKeepsTodaysCheckboxAndRollsHistoryToCSV() async throws {
        let store = store()
        let rule = RecurrenceDraft(start: today).rule
        let habit = try await store.create(NoteDraft(status: .habit, changes: [.recurrence(rule), .timeOfDay(.morning), .reminderTimes([LocalTime("09:00")])]), named: "Run")
        #expect(habit.isHabit)
        let marked = try await store.apply([.mark(.twice, on: today)], to: habit).task
        #expect(marked.marks[today] == .twice)
        #expect(try text().contains("- [t] Run 📅 \(today)"))
        let loaded = try await store.load().tasks.first
        #expect(loaded?.marks[today] == .twice && loaded?.habit.timeOfDay == .morning && loaded?.recurrence == rule)
        let tomorrow = self.store(today: today.adding(days: 1))
        let rolled = try #require(try await tomorrow.load().tasks.first)
        #expect(rolled.dayMark(on: today) == .twice)
        #expect(try history(of: habit).contains("\(today),t"))
        #expect(try text().contains("- [ ] Run 📅 \(today.adding(days: 1))"))
        _ = try await tomorrow.apply([.mark(nil, on: today)], to: rolled)
        #expect(try await tomorrow.load().tasks.first?.dayMark(on: today) == nil)
        #expect(try await store.filedTasks().isEmpty, "a habit's lines are not done tasks")
    }

    @Test func doneListExcludesHistoryOfHabitsInTrash() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        _ = try await store.apply([.mark(.done, on: today.adding(days: -1)), .mark(.done, on: today)], to: habit)
        let task = try await store.create(draft(), named: "Buy shoes")
        _ = try await store.fileAway(task)
        _ = try await store.deleteFamily(habit)

        let history = try String(contentsOf: doneFile, encoding: .utf8)
        #expect(!history.contains("Run"))
        #expect(try await store.filedTasks().map(\.name) == ["Buy shoes"])
    }

    @Test func quantityStatesUseCheckboxesAndOnlyDoneCarriesAnAmount() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        let marked = try await store.apply([.mark(.twice, on: today)], to: habit).task
        let tracking = HabitQuantity(maximum: 10, step: 1)
        let recording = try await store.apply([.habitQuantityTracking(tracking), .habitQuantity(.amount(1), on: today)], to: marked).task
        let loaded = try await store.load().tasks.first
        #expect(try text().contains("[1] Run 📅 \(today)"))
        #expect(loaded?.habit.quantityTracking == tracking && loaded?.quantityEntry(on: today) == .amount(1))
        #expect(loaded?.isDone(on: today) == true)

        let marking = TaskMarking(today: today)
        let attempted = try await store.apply(marking.changes(marking: recording, as: .partial), to: recording).task
        #expect(try text().contains("- [/] Run 📅 \(today)"))
        #expect(try !text().contains("[1] Run 📅 \(today)"))
        #expect(try await store.load().tasks.first?.quantityEntry(on: today) == .partial)
        #expect(!attempted.isDone(on: today) && !DayItem(habit: attempted, on: today).isFinished)

        let completed = try await store.apply([.habitQuantity(.amount(2), on: today)], to: attempted).task
        #expect(completed.quantityEntry(on: today) == .amount(2) && DayItem(habit: completed, on: today).isFinished)
        #expect(try !text().contains("- [/] Run 📅 \(today)"))
        _ = try await store.apply(marking.changes(marking: completed, as: nil), to: completed)
        let cleared = try await store.load().tasks.first
        #expect(cleared?.quantityEntry(on: today) == nil && cleared?.isDone(on: today) == false)
        #expect(try text().contains("- [ ] Run 📅 \(today)"))
        #expect(try !text().contains("Run 🔢 2 ✅ \(today)"))
        #expect(cleared?.dayMark(on: today) == nil)
        #expect(try await store.filedTasks().isEmpty)
    }

    @Test func oldQuantityTagsMigrateWithoutLosingTheCheckboxState() async throws {
        let store = store()
        let tracking = HabitQuantity(maximum: 10, step: 1)
        let habit = try await store.create(NoteDraft(status: .habit, changes: [.habitQuantityTracking(tracking)]), named: "Run")
        let yesterday = today.adding(days: -1)
        let earlier = today.adding(days: -2)
        try """
        ## Done
        - [/] Run 🔢 partial ✅ \(today) 🆔 \(habit.id.value)
        - [x] Run 🔢 0 ✅ \(yesterday) 🆔 \(habit.id.value)
        - [x] Run 🔢 2 ✅ \(earlier) 🆔 \(habit.id.value)
        """.write(to: doneFile, atomically: true, encoding: .utf8)

        let loaded = try await store.load().tasks.first
        #expect(loaded?.quantityEntry(on: today) == .partial)
        #expect(loaded?.quantityEntry(on: yesterday) == nil)
        #expect(loaded?.quantityEntry(on: earlier) == .amount(2))
        let migrated = try String(contentsOf: doneFile, encoding: .utf8)
        #expect(!migrated.contains("Run"))
        #expect(try text().contains("- [/] Run 📅 \(today)"))
        #expect(try history(of: habit).contains("\(yesterday),0"))
        #expect(try history(of: habit).contains("\(earlier),2"))
    }

    @Test func aRenameKeepsTheHabitsDaysAndSubtasks() async throws {
        let store = store()
        let parent = try await store.create(NoteDraft(status: .thisWeek), named: "Old")
        _ = try await store.create(NoteDraft.subtask(of: "Old"), named: "Child")
        _ = try await store.rename(parent, to: "New", dependents: [])
        #expect(try await store.load().tasks.first { $0.name == "Child" }?.projects == ["New"])
        await #expect(throws: TaskStoreError.nameTaken("Child")) { try await store.rename(parent, to: "Child", dependents: []) }
    }

    @Test func deletingErasesTheMarkdownRows() async throws {
        let store = store()
        let task = try await store.create(draft(), named: "Milk")
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        #expect(try await store.delete(task) != nil)
        #expect(try await store.delete(habit) != nil)
        #expect(try await store.load().tasks.isEmpty)
        let written = try text()
        #expect(!written.contains("Milk") && !written.contains("Run"))
    }

    @Test func deletingAnOrdinaryParentKeepsItsRepeatingChildAtTheRoot() async throws {
        let repository = store()
        let parent = try await repository.create(draft(), named: "Parent")
        _ = try await repository.create(.subtask(of: parent), named: "Child")
        let repeatable = try await repository.create(NoteDraft(status: .habit), named: "Repeat")
        _ = try await repository.apply([.parent(parent.name)], to: repeatable)
        _ = try await repository.delete(parent)
        let remaining = try await repository.load().tasks
        #expect(remaining.map(\.id) == [repeatable.id])
        #expect(remaining.first?.projects.isEmpty == true)
    }

    @Test func aTickOnAHabitsLineInObsidianIsItsMark() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        #expect(try text().contains("#### Morning\n- [ ] Run 📅 \(today.isoString) 🆔 \(habit.id.value)"))
        try write(try text().replacingOccurrences(of: "- [ ] Run", with: "- [x] Run"))
        let loaded = try await store.load().tasks
        #expect(loaded.first?.marks[today] == .done)
    }

    /// The mirror writes the habits' lines only: a task's line says itself where it stands, and stays where it is.
    @Test func theMirrorWritesThePoolSectionsAndRowOrder() async throws {
        let store = store()
        _ = try await store.create(draft(), named: "A")
        _ = try await store.create(draft(), named: "B")
        _ = try await store.create(draft(), named: "C")
        _ = try await store.mirror(DayMirror(sections: [.init(title: "Evening", names: ["B", "A"])], timed: [:]))
        let written = try text()
        #expect(written.contains("#### Evening\n- [ ] B\n- [ ] A"))
        let after = try await store.load().tasks
        #expect(after.filter { $0.poolSection == "evening" }.map(\.name) == ["B", "A"])
        #expect(after.first { $0.name == "C" }?.isInTodayPool == true)
        #expect(!written.contains("in_today_pool") && !written.contains("section_evening"))
    }

    @Test func aLineTypedByHandGetsItsIDAndAStrangeSectionStays() async throws {
        try write("## Now\n- [ ] By hand\n\n## Ideas\nfree text\n")
        let store = store()
        let tasks = try await store.load().tasks
        #expect(tasks.first?.name == "By hand" && tasks.first?.id != .unsaved)
        #expect(try text().contains("## Ideas\nfree text"))
    }

    /// A habit's line moved by hand to a later day (kept out of today) comes back as news once; the app's own look does not.
    @Test func aLookChangedInTheFileComesBackAndTheAppsOwnDoesNot() async throws {
        let store = store()
        _ = try await store.create(NoteDraft(status: .habit, changes: [.recurrence(RecurrenceDraft(start: today).rule)]), named: "Run")
        _ = try await store.load()
        await store.accept(try #require(await store.currentLook()))
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        #expect(await store.changedLook() == nil, "what the app wrote itself")
        let tomorrow = today.adding(days: 1).isoString
        try write(try text().replacingOccurrences(of: "Run 📅 \(today.isoString)", with: "Run 📅 \(tomorrow)"))
        let look = try #require(await store.changedLook())
        #expect(look.skipped == ["Run"])
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        #expect(try text().contains("Run 📅 \(tomorrow)"), "not written over until it is taken in")
        await store.accept(look)
        #expect(await store.changedLook() == nil)
    }

    /// The next day the file's look is yesterday's: no news.
    @Test func yesterdaysLookIsNoNews() async throws {
        let first = store()
        _ = try await first.create(NoteDraft(status: .habit, changes: [.recurrence(RecurrenceDraft(start: today).rule)]), named: "Run")
        _ = try await first.load()
        await first.accept(try #require(await first.currentLook()))
        try await first.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        try write(try text().replacingOccurrences(of: "Run 📅 \(today.isoString)", with: "Run 📅 \(today.adding(days: 1).isoString)"))
        #expect(await first.changedLook() != nil)
        #expect(await store(today: LocalDate("2026-10-22")).changedLook() == nil)
    }

    // MARK: - Names

    @Test func aNameInDoneOrTheTrashIsFreeForANewTask() async throws {
        let store = store()
        let done = try await store.create(draft(), named: "Haircut")
        _ = try await store.fileAway(done)
        let again = try await store.create(draft(), named: "Haircut")
        #expect(again.name == "Haircut")
        _ = try await store.delete(again)
        let third = try await store.create(draft(), named: "Haircut")
        #expect(third.name == "Haircut")
        let written = try text()
        #expect(written.contains("- [x] Haircut\n"))
        #expect(written.contains("- [ ] Haircut\n"), "a plain task keeps no id in the file: \(third.name)")
        #expect(try await store.load().tasks.map(\.name) == ["Haircut"])
    }

    // MARK: - The file's words

    /// An older file's titles go by today's, its Now joins Next actions in today's pool, and fields no longer kept go.
    @Test func olderTitlesAndFieldsTurnIntoTodaysOnTheFirstRead() async throws {
        try write("## Inbox\n- [ ] Idea ➕ 2026-11-01 🆔 i1\n## Now\n- [ ] Milk ➕ 2026-11-01 🆔 m1\n## Soon\n- [ ] Later 🆔 l1\n")
        let tasks = try await store().load().tasks
        #expect(Set(tasks.map(\.name)) == ["Idea", "Milk", "Later"])
        let written = try text()
        #expect(!written.contains("Inbox") && !written.contains("## Now") && !written.contains("\n## Today\n") && !written.contains("➕"))
        #expect(written.contains("#### Day\n- [ ] Later\n- [ ] Idea\n- [ ] Milk\n"))
    }

    @Test func theOlderHighPriorityMarkTurnsIntoTheWarningSign() async throws {
        try write("## Soon\n- [ ] Call 🔥 🆔 c1\n")
        let task = try #require(try await store().load().tasks.first)
        #expect(task.isHighPriority)
        #expect(try text().contains("- [ ] Call ⚠️\n"))
    }

    @Test func twoFiledTasksOfOneNameAreToldApartAndOldIDsLeave() async throws {
        let store = store()
        try write("## Next actions\n- [ ] Parent 🆔 p1\n## Someday\n- [ ] Child 🔼 p1 🆔 c1\n")
        let tasks = try await store.load().tasks
        #expect(tasks.first { $0.name == "Child" }?.projects == ["Parent"], "the parent is found by its old id")
        #expect(try text().contains("- [ ] Child 🔼 Parent\n"))
        let again = try await store.load().tasks
        #expect(again.first { $0.name == "Child" }?.projects == ["Parent"], "and by its name from then on")
        let first = try await store.create(draft(), named: "Haircut")
        _ = try await store.fileAway(first)
        let second = try await store.create(draft(), named: "Haircut")
        _ = try await store.fileAway(second)
        let filed = try await store.filedTasks()
        #expect(Set(filed.map(\.id)).count == 2)
        _ = try await store.unfile(try #require(filed.first))
        #expect(try await store.filedTasks().count == 1)
    }

    @Test func openObsidianNamesTheLineAndLeavesTheFileAsItIs() async throws {
        let store = store()
        _ = try await store.create(draft(), named: "One")
        let task = try await store.create(draft(), named: "Two")
        let before = try text()
        let url = try #require(await store.externalURL(for: task))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host() == "superpooper-line")
        let line = try #require(items.first { $0.name == "line" }?.value.flatMap(Int.init))
        #expect(before.components(separatedBy: "\n")[line] == "- [ ] Two")
        #expect(items.first { $0.name == "name" }?.value == "Two")
        #expect(try text() == before)
    }

    @Test func aHabitOpensOnItsOpenLineNotItsDaysInDone() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        _ = try await store.apply([.mark(.done, on: today.adding(days: -1))], to: habit)
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        let url = try #require(await store.externalURL(for: habit))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let line = try #require(items.first { $0.name == "line" }?.value.flatMap(Int.init))
        #expect(try text().components(separatedBy: "\n")[line].hasPrefix("- [ ] Run"))
    }

    /// Skip today: the day's look has no line for the habit, so its one line takes the rule's next day and goes to Soon.
    @Test func aSkippedHabitsLineMovesToSoonOnItsNextDay() async throws {
        let store = store()
        let rule = RecurrenceDraft(start: today).rule
        let habit = try await store.create(NoteDraft(status: .habit, changes: [.recurrence(rule)]), named: "Run")
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Run"])], timed: [:]))
        #expect(try text().contains("- [ ] Run 📅 \(today.isoString)"))
        try await store.mirror(DayMirror(sections: [], timed: [:]))
        let lines = try text().components(separatedBy: "\n")
        let soon = try #require(lines.firstIndex(of: "## Next actions"))
        let line = try #require(lines.firstIndex { $0.hasPrefix("- [ ] Run") && $0.contains(habit.id.value) })
        #expect(line > soon)
        #expect(lines[line].contains("📅 \(today.adding(days: 1).isoString)"))
    }

    /// A habit with no line yet (a twice-a-day one written anew in the morning) takes its place in the day's order, its
    /// routine's: right after the line before it, not on top of the list.
    @Test func aNewHabitLineGoesAfterTheLineBeforeItNotOnTop() async throws {
        let store = store()
        let rule = RecurrenceDraft(start: today).rule
        for name in ["Water", "Shower", "Pushups"] {
            _ = try await store.create(NoteDraft(status: .habit, changes: [.recurrence(rule)]), named: name)
        }
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Water", "Shower"])], timed: [:]))
        try await store.mirror(DayMirror(sections: [.init(title: "Morning", names: ["Water", "Shower", "Pushups"])], timed: [:]))
        let lines = try text().components(separatedBy: "\n")
        let place = { (name: String) in try #require(lines.firstIndex { $0.hasPrefix("- [ ] \(name)") }) }
        #expect(try place("Water") < place("Shower"))
        #expect(try place("Shower") < place("Pushups"), "after the routine's line before it")
    }

    /// Skipped with no day of its own tomorrow: tomorrow's pool, no time, marked overdue.
    @Test func aSkippedHabitWithNoDayTomorrowStandsThereOverdue() async throws {
        let store = store()
        var weekly = RecurrenceDraft(start: today)
        weekly.frequency = .weekly
        let rule = weekly.rule
        _ = try await store.create(NoteDraft(status: .habit, changes: [.recurrence(rule)]), named: "Bins")
        try await store.mirror(DayMirror(sections: [], timed: [:], skipped: ["Bins"]))
        let line = try #require(try text().components(separatedBy: "\n").first { $0.hasPrefix("- [ ] Bins") })
        #expect(line.contains("📅 \(today.adding(days: 1).isoString)") && line.contains("🕰️"))
    }

    /// An undated line in an older file's Today is in today's pool; a new undated task waits in Next actions, out of it.
    @Test func anOlderTodaysLineIsInThePoolAndANewOneIsNot() async throws {
        try write("%% day \(today.isoString) %%\n## Today\n- [ ] Old\n")
        let store = store()
        _ = try await store.load()
        _ = try await store.create(draft(), named: "New")
        let lines = try text().components(separatedBy: "\n")
        #expect(lines.contains("- [ ] Old") && lines.contains("- [ ] New"))
    }

    /// An archived line stays in the archive, whatever date and time it has.
    @Test func archivedRowsReturnWithTheirDueDate() async throws {
        let line = "- [ ] Old 📅 \(today.adding(days: -3).isoString) ⏰ 10:00"
        try write("## Next actions\n## Archive\n\(line)\n")
        let restored = try #require(try await store().load().tasks.first)
        #expect(restored.name == "Old" && restored.status == .thisWeek && restored.isOverdue)
        #expect(!FileManager.default.fileExists(atPath: archiveFile.path))
    }

    @Test func archiveMigrationRestoresFamiliesBeforeExistingRows() async throws {
        try write("## Next actions\n- [ ] Existing\n")
        try "## Archive\n- [ ] Parent\n    - [ ] Child\n".write(to: archiveFile, atomically: true, encoding: .utf8)
        let loaded = try await store().load().tasks
        #expect(loaded.map(\.name) == ["Parent", "Child", "Existing"])
        #expect(loaded.first { $0.name == "Child" }?.projects == ["Parent"])
        #expect(!FileManager.default.fileExists(atPath: archiveFile.path))
    }

    @Test func inlineArchiveMigrationKeepsExistingRowsAndHandwrittenNotes() async throws {
        let store = store()
        try write("## Next actions\n## Archive\n- [ ] Old\n")
        try "Intro\n\n## Archive\n- [ ] Already here\n\n## Notes\nManual text\n"
            .write(to: archiveFile, atomically: true, encoding: .utf8)
        let scan = try await store.load()
        #expect(Set(scan.tasks.map(\.name)) == ["Old", "Already here"])
        let backups = folder.appendingPathComponent("Backups")
        let archivedCopy = try #require(FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
            .map { $0.appendingPathComponent(format.archiveFile) }.first { FileManager.default.fileExists(atPath: $0.path) })
        let original = try String(contentsOf: archivedCopy, encoding: .utf8)
        #expect(original.contains("Intro") && original.contains("## Notes\nManual text"))
        #expect(try await store.load().tasks.count == 2)
        #expect(!FileManager.default.fileExists(atPath: archiveFile.path))
    }

    /// Done's lines live in a file of their own, an older file's move there.
    @Test func completingADetachedChildReturnsItAtTheEndUntilTheFamilyIsDone() async throws {
        try write("## Next actions\n- [ ] Parent\n    - [ ] First\n## Someday\n- [ ] Detached 🔼 Parent\n")
        let store = store()
        let initial = try await store.load().tasks
        let parent = try #require(initial.first { $0.name == "Parent" })
        _ = try await store.rename(parent, to: "New parent", dependents: [])
        let child = try #require(try await store.load().tasks.first { $0.name == "Detached" })
        #expect(child.projects == ["New parent"])
        _ = try await store.apply([.complete(on: today)], to: child)
        let checked = try text()
        #expect(checked.contains("    - [ ] First\n    - [x] Detached\n"))
        #expect(!checked.contains("🔼 New_parent"))
        #expect(try await store.filedTasks().isEmpty)

        let updated = try #require(try await store.load().tasks.first { $0.name == "New parent" })
        let completed = try await store.apply([.complete(on: today)], to: updated).task
        _ = try await store.fileAway(completed)
        let done = try String(contentsOf: doneFile, encoding: .utf8)
        #expect(done.contains("### \(today)\n- [x] New parent"))
        #expect(try await store.filedTasks().map(\.name) == ["New parent", "First", "Detached"])
    }

    @Test func anOrdinaryCompletionKeepsTheQuantityChildAndUsesOne() async throws {
        let store = store()
        let parent = try await store.create(draft(), named: "Parent")
        let repeatable = try await store.create(NoteDraft(status: .habit, changes: [.habitQuantityTracking(HabitQuantity(maximum: 5, step: 1))]),
                                                named: "Count")
        _ = try await store.apply([.parent(parent.name)], to: repeatable)
        let done = try await store.apply([.complete(on: today)], to: parent).task
        _ = try await store.fileAway(done)
        let remaining = try #require(try await store.load().tasks.first)
        #expect(remaining.id == repeatable.id && remaining.projects.isEmpty)
        #expect(remaining.quantityEntry(on: today) == .amount(1))
        #expect(try await store.filedTasks().map(\.name) == ["Parent"])
    }

    @Test func migrationLeavesYamlAtTheStartAndSeparatesItFromTheBody() async throws {
        try write("---\naliases: []\n---\n## Next actions\n- [ ] Example\n")
        _ = try await store().load()
        #expect(try text().hasPrefix("---\naliases: []\n---\n\n%% format 2 %%\n%% checkbox format 2 %%\n%% day \(today) %%"))
    }

    @Test func doneMovesToItsOwnFile() async throws {
        try write("## Next actions\n## Done\n- [x] Old ✅ 2026-01-01\n")
        _ = try await store().load()
        let tasks = try String(contentsOf: file, encoding: .utf8)
        let done = try String(contentsOf: file.deletingLastPathComponent().appendingPathComponent(format.doneFile), encoding: .utf8)
        #expect(!tasks.contains("Old") && !tasks.contains("## Done"))
        #expect(done.contains("## Done\n### 2026-01-01\n- [x] Old"))
    }

    /// A new day takes off every pool mark and puts it on what is due: what is undated in Next actions, and what is dated
    /// today or earlier in any list. A passed date stays (a deadline) and is marked overdue, its time gone; a later date,
    /// and an undated task of a later list, stay out. Sections that do not last go.
    @Test func aNewDayPutsWhatIsDueInThePool() async throws {
        let later = today.adding(days: 3).isoString
        let past = today.adding(days: -2).isoString
        try write("%% day \(today.adding(days: -1).isoString) %%\n\n## Next actions\n- [ ] Idle 🏊 section_after_work\n- [ ] Later 📅 \(later) 🏊 in_today_pool\n"
                  + "- [ ] Early 🏊 section_morning\n## Soon\n- [ ] Far 🏊 in_today_pool\n## Someday\n- [ ] Past 📅 \(past) ⏰ 10:00\n")
        let tasks = try await store().load().tasks
        let pooled = Set(tasks.filter(\.isInTodayPool).map(\.name))
        #expect(pooled == ["Early", "Idle"])
        let lines = try text().components(separatedBy: "\n")
        #expect(lines.contains("- [ ] Idle") && lines.contains("- [ ] Early"))
        #expect(lines.contains("- [ ] Later 📅 \(later)") && lines.contains("- [ ] Far"))
        #expect(lines.contains("- [ ] Past 📅 \(past) 🕰️"))
        #expect(lines.first == "" && lines.contains("%% day \(today.isoString) %%"))
    }

    /// The day can bring a root forward without pulling a dated child away from its own family.
    @Test func aDueTaskOfALaterListMovesToNextActions() async throws {
        try write("%% day \(today.adding(days: -1).isoString) %%\n\n## Next actions\n## Soon\n- [ ] Trip\n    - [ ] Visa 📅 \(today.isoString)\n"
                  + "## Someday\n- [ ] Paint 📅 \(today.isoString)\n")
        let tasks = try await store().load().tasks
        #expect(tasks.filter(\.isInTodayPool).allSatisfy { $0.status == .thisWeek })
        #expect(Set(tasks.filter(\.isInTodayPool).map(\.name)) == ["Paint", "Visa"])
        let file = try text()
        #expect(file.contains("- [ ] Paint 📅 \(today.isoString)\n"))
        #expect(file.contains("- [ ] Visa 📅 \(today.isoString) 🔼 Trip"))
        #expect(tasks.first { $0.name == "Visa" }?.status == .thisWeek)
    }

    /// Kept out of tomorrow in yesterday's review: the day's turn leaves it out of the pool and takes the mark away.
    @Test func aTaskKeptOutOfTomorrowStaysOut() async throws {
        try write("%% day \(today.adding(days: -1).isoString) %%\n\n## Next actions\n- [ ] Idle 🏊 not_tomorrow_pool\n- [ ] Other\n")
        let tasks = try await store().load().tasks
        #expect(tasks.first { $0.name == "Idle" }?.isInTodayPool == false && tasks.first { $0.name == "Other" }?.isInTodayPool == true)
        #expect(try text().contains("#### Day\n- [ ] Other\n"))
    }

    /// A task added during the day waits for the next morning.
    @Test func theSameDayLeavesNextActionsAsItIs() async throws {
        try write("%% day \(today.isoString) %%\n\n## Next actions\n- [ ] New\n")
        let tasks = try await store().load().tasks
        #expect(tasks.first?.due == nil && tasks.first?.isInTodayPool == false)
    }

    /// Not today during the day: out of the pool, its date and list kept, until the next morning brings it back.
    @Test func notTodayTakesTheMarkOnly() async throws {
        try write("%% day \(today.isoString) %%\n\n## Next actions\n## Soon\n- [ ] Call 📅 \(today.isoString) 🏊 in_today_pool\n")
        let store = store()
        let task = try #require(try await store.load().tasks.first)
        #expect(task.status == .thisWeek)
        _ = try await store.apply([.inTodayPool(false)], to: task)
        let reloaded = try #require(try await store.load().tasks.first)
        #expect(reloaded.due == TaskDue(day: today) && !reloaded.isInTodayPool && reloaded.status == .thisWeek)
        #expect(try text().contains("### Not Today\n- [ ] Call 📅 \(today.isoString)\n"))
    }

    /// A date set to today or earlier brings a task into the pool; a later one takes it out.
    @Test func aDateDecidesThePoolWhenItIsSet() async throws {
        try write("%% day \(today.isoString) %%\n\n## Next actions\n- [ ] Call\n")
        let store = store()
        let task = try #require(try await store.load().tasks.first)
        let dated = try await store.apply([.due(TaskDue(day: today))], to: task).task
        #expect(dated.isInTodayPool)
        let later = try await store.apply([.due(TaskDue(day: today.adding(days: 1)))], to: dated).task
        #expect(!later.isInTodayPool)
    }

    /// An older file's Today joins Next actions once, with a backup: its open lines are in the pool, each group's title is
    /// its section's tag (Day, the rest, has none), and its headings make no projects. The date the morning gave a line
    /// with no time goes (the mark says it now); a time keeps its date, and so does a later date.
    @Test func anOlderFilesTodayBecomesTags() async throws {
        try write("%% format 2 %%\n%% day \(today.isoString) %%\n\n## Today\n- [ ] Timed 📅 \(today.isoString) 🕐 10:00\n### Morning\n- [ ] Stretch 📅 \(today.isoString)\n"
                  + "### Day\n- [ ] Mail\n    - [ ] Reply\n### After work\n- [ ] Cook 📅 \(today.adding(days: 2).isoString)\n## Next actions\n- [ ] Waiting\n## Soon\n")
        let tasks = try await store().load().tasks
        #expect(Set(tasks.filter(\.isInTodayPool).map(\.name)) == ["Stretch", "Mail", "Reply"])
        #expect(tasks.first { $0.name == "Stretch" }?.poolSection == "morning")
        #expect(tasks.first { $0.name == "Mail" }?.poolSection == "day" && tasks.first { $0.name == "Cook" }?.isInTodayPool == false)
        #expect(tasks.allSatisfy { !$0.showsAsProject })
        let file = try text()
        #expect(!file.contains("\n## Today\n") && file.contains("### Today Pool"))
        #expect(file.contains("#### Morning\n- [ ] Stretch\n") && file.contains("- [ ] Timed 📅 \(today.isoString) 🕐 10:00\n"))
        #expect(file.contains("- [ ] Cook 📅 \(today.adding(days: 2).isoString)\n"))
    }

    /// The pool's older hashtags are read as before and written as the swimmer's marks with the first read, the file kept
    /// as it was in a backup first (D-187).
    @Test func olderPoolHashtagsBecomeTheSwimmersMarks() async throws {
        try write("%% format 2 %%\n%% day \(today.isoString) %%\n\n## Next actions\n- [ ] Stretch #in_today_pool #section_morning\n"
                  + "- [ ] Mail #not_tomorrow\n## Soon\n")
        let tasks = try await store().load().tasks
        #expect(tasks.first { $0.name == "Stretch" }.map { $0.isInTodayPool && $0.poolSection == "morning" } == true)
        #expect(tasks.first { $0.name == "Mail" }?.isNotTomorrow == true)
        let file = try text()
        #expect(!file.contains("#in_today_pool") && !file.contains("#section_") && !file.contains("#not_tomorrow"))
        #expect(file.contains("#### Morning\n- [ ] Stretch\n") && file.contains("- [ ] Mail 🏊 not_tomorrow_pool"))
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Backups").path)
        #expect(backups.contains { $0.contains("poolmarks") })
    }

    /// The mirror says where each habit's line stands, and the item read back knows it: open today it stands on today,
    /// closed it goes on to its next day.
    @Test func aHabitKnowsTheDayOfItsLine() async throws {
        let store = store()
        var water = try await store.create(habitDraft(RecurrenceDraft(start: today).rule), named: "Water")
        let open = try await store.mirror(DayMirror(sections: [DayMirror.Section(title: "Day", names: ["Water"])], timed: [:], skipped: []))
        #expect(open?[water.id]?.day == today)
        water = try await store.apply([.mark(.done, on: today)], to: water).task
        let closed = try await store.mirror(DayMirror(sections: [], timed: [:], skipped: []))
        #expect(closed?[water.id]?.day == today)
        #expect(try await store.load().tasks.first { $0.name == "Water" }?.nextLine?.day == today)
    }

    // MARK: - Subtasks go with their parent

    private func parentAndStore(_ lines: String) async throws -> (TaskFileStore, [TaskItem]) {
        try write("%% day \(today.isoString) %%\n\n\(lines)")
        let store = store()
        return (store, try await store.load().tasks)
    }

    /// A subtask added under a task of today's pool stands under it, on its day, and is not in Next actions.
    @Test func aNewSubtaskOfATodayTaskStandsUnderIt() async throws {
        let (store, tasks) = try await parentAndStore("## Next actions\n- [ ] Pack 📅 \(today.isoString) 🏊 in_today_pool\n## Soon\n")
        let child = try await store.create(.subtask(of: try #require(tasks.first)), named: "Earrings")
        #expect(child.due == TaskDue(day: today) && child.isInTodayPool && child.projects == ["Pack"])
        #expect(try text().replacingOccurrences(of: "\n\n", with: "\n").contains("- [ ] Pack 📅 \(today.isoString)\n    - [ ] Earrings\n"))
    }

    /// In a later day's or another list's parent the same: the subtask does not fall out to Next actions.
    @Test func aNewSubtaskGoesToItsParentsList() async throws {
        let later = today.adding(days: 3)
        let (store, tasks) = try await parentAndStore("## Today\n## Next actions\n- [ ] Trip 📅 \(later.isoString)\n## Soon\n- [ ] Far\n## Someday\n")
        let trip = try await store.create(.subtask(of: try #require(tasks.first { $0.name == "Trip" })), named: "Tickets")
        let far = try await store.create(.subtask(of: try #require(tasks.first { $0.name == "Far" })), named: "Plan")
        #expect(trip.due == TaskDue(day: later) && far.status == .halfYear && far.due == nil)
        #expect(try text().replacingOccurrences(of: "\n\n", with: "\n").contains("- [ ] Trip 📅 \(later.isoString)\n    - [ ] Tickets\n## Soon\n- [ ] Far\n    - [ ] Plan\n"))
    }

    /// The parent moves, and whatever has no date of its own moves with it and is told so; a time of its own stays.
    @Test func subtasksFollowTheirParentsDate() async throws {
        let (store, tasks) = try await parentAndStore("## Today\n- [ ] Pack 📅 \(today.isoString)\n    - [ ] Earrings\n    - [ ] Call 📅 \(today.isoString) 🕐 10:00\n## Next actions\n")
        let result = try await store.apply([.due(nil)], to: try #require(tasks.first { $0.name == "Pack" }))
        let earrings = try #require(result.subtasks.first { $0.name == "Earrings" })
        #expect(earrings.due == nil)
        #expect(result.subtasks.first { $0.name == "Call" }?.due == TaskDue(day: today, time: LocalTime(hour: 10, minute: 0)))
    }

    /// Not today on a subtask: it leaves the pool and stays under its parent.
    @Test func aSubtaskTakenOutOfTheDayKeepsItsParentLink() async throws {
        let (store, tasks) = try await parentAndStore("## Next actions\n- [ ] Pack 📅 \(today.isoString) 🏊 in_today_pool\n    - [ ] Earrings 🏊 in_today_pool\n")
        let out = try await store.apply([.inTodayPool(false)], to: try #require(tasks.first { $0.name == "Earrings" }))
        #expect(!out.task.isInTodayPool && out.task.projects == ["Pack"])
        #expect(try text().contains("### Not Today\n- [ ] Earrings 🔼 Pack\n"))
        let reloaded = try #require(try await store.load().tasks.first { $0.name == "Earrings" })
        _ = try await store.apply([.inTodayPool(true)], to: reloaded)
        #expect(try text().contains("- [ ] Pack 📅 \(today.isoString)\n    - [ ] Earrings\n"))
    }

    /// An edit of a following subtask does not write its parent's day into it; the next morning takes a stray line back.
    @Test func aFollowingSubtaskKeepsNoDateOfItsOwn() async throws {
        let (store, tasks) = try await parentAndStore("## Next actions\n- [ ] Pack 📅 \(today.isoString) 🏊 in_today_pool\n    - [ ] Earrings 🏊 in_today_pool\n")
        _ = try await store.apply([.highPriority(true)], to: try #require(tasks.first { $0.name == "Earrings" }))
        #expect(try text().contains("    - [ ] Earrings ⚠️\n"))
        let yesterday = today.adding(days: -1).isoString
        try write("%% day \(yesterday) %%\n\n## Next actions\n- [ ] Pack 📅 \(yesterday)\n- [ ] Earrings 🔼 Pack\n")
        let morning = try await self.store().load().tasks
        #expect(morning.first { $0.name == "Earrings" }?.due == TaskDue(day: LocalDate(yesterday)))
        #expect(try text().contains("- [ ] Pack 📅 \(yesterday) 🕰️\n    - [ ] Earrings\n"))
    }


    @Test func movingMixedDateSiblingsSurvivesReloadWithoutAddingADate() async throws {
        let (store, tasks) = try await parentAndStore("""
        ## Next actions
        - [ ] Parent 📅 \(today.isoString)
            - [ ] Dated 📅 \(today.isoString)
                - [ ] Grandchild
            - [ ] Undated
        """)
        let dated = try #require(tasks.first { $0.name == "Dated" })
        let undated = try #require(tasks.first { $0.name == "Undated" })
        _ = try await store.reorder([undated.id, dated.id])
        _ = try await store.apply([.highPriority(true)], to: undated)
        let reloaded = try await store.load().tasks
        let siblings = reloaded.filter { $0.projects == ["Parent"] }.inStoreOrder
        #expect(siblings.map(\.name) == ["Undated", "Dated"])
        #expect(siblings.map(\.ownDue) == [nil, TaskDue(day: today)])
        #expect(reloaded.first { $0.name == "Grandchild" }?.projects == ["Dated"])
    }

    /// Parents that name each other stay as they are: no line is lost.
    @Test func aLoopOfParentsLosesNoLine() async throws {
        let (_, tasks) = try await parentAndStore("## Today\n## Next actions\n- [ ] A 🔼 B\n- [ ] B 🔼 A\n")
        #expect(Set(tasks.map(\.name)) == ["A", "B"])
        #expect(try text().contains("A") && text().contains("B"))
    }

    /// Started is the checkbox's slash; the tags of a while ago become it or go, Waiting's section joins Next actions.
    @Test func startedIsTheBoxAndWaitingIsGone() async throws {
        try write("## Soon\n- [/] Begun\n- [ ] Tagged ▶️\n- [ ] Held ⏸️\n## Half year\n- [ ] Far\n## Waiting\n- [ ] Pending\n")
        let tasks = try await store().load().tasks
        #expect(tasks.first { $0.name == "Begun" }?.isStarted == true)
        #expect(tasks.first { $0.name == "Tagged" }?.isStarted == true)
        #expect(tasks.first { $0.name == "Held" }?.isStarted == false)
        #expect(tasks.first { $0.name == "Pending" }?.status == .thisWeek)
        #expect(tasks.first { $0.name == "Far" }?.status == .halfYear)
        let written = try text()
        #expect(written.contains("- [/] Tagged"))
        #expect(!written.contains("▶️") && !written.contains("⏸️") && !written.contains("Waiting") && !written.contains("Half year"))
    }

    /// In a file of the older format the alarm clock was only a time: nothing starts to ring. A real alarm stays one.
    @Test func olderLinesKeepTheirMeaning() async throws {
        let day = today.isoString
        try write("## Today\n- [ ] Plain 📅 \(day) ⏰ 10:00\n- [ ] Rings 📅 \(day) ⏰ 11:00 🚨 default\n- [ ] Tune 📅 \(day) ⏰ 12:00 🚨 chime\n")
        let tasks = try await store().load().tasks
        #expect(tasks.first { $0.name == "Plain" }?.alarms.isEmpty == true)
        #expect(tasks.first { $0.name == "Rings" }?.alarms == [TimeAlarm()])
        #expect(tasks.first { $0.name == "Tune" }?.alarms == [TimeAlarm(sound: "chime")])
        let written = try text()
        #expect(written.contains("%% format 2 %%"))
        #expect(written.contains("- [ ] Plain 📅 \(day) 🕐 10:00\n"))
        #expect(written.contains("- [ ] Rings 📅 \(day) ⏰ 11:00\n"))
        #expect(written.contains("- [ ] Tune 📅 \(day) ⏰ 12:00 🎵 chime\n"))
    }

    /// The clock for a time, the alarm clock for one that rings, back to the clock when the alarm goes.
    @Test func anAlarmSwapsTheTimesMarker() async throws {
        let store = store()
        let day = today.isoString
        let task = try await store.create(draft([.due(TaskDue(day: today, time: LocalTime("15:00")))]), named: "Call")
        #expect(try text().contains("- [ ] Call 📅 \(day) 🕐 15:00"))
        let ringing = try await store.apply([.alarms([TimeAlarm()])], to: task).task
        #expect(try text().contains("- [ ] Call 📅 \(day) ⏰ 15:00\n"))
        #expect(try await store.load().tasks.first?.alarms == [TimeAlarm()], "and it is read back so")
        _ = try await store.apply([.alarms([])], to: ringing)
        #expect(try text().contains("- [ ] Call 📅 \(day) 🕐 15:00\n"))
    }

    @Test func anOldOpenMarkIsNoPartOfTheNameAndGoesWithTheNextWrite() async throws {
        try write("## Today\n- [ ] One ^open\n- [ ] Two\n")
        let store = store()
        let task = try #require(try await store.load().tasks.first { $0.name == "One" })
        _ = try await store.apply([.highPriority(true)], to: task)
        #expect(try text().contains("^open") == false)
    }

    @Test func renamingAHabitPreservesItsMark() async throws {
        let store = store()
        let habit = try await store.create(NoteDraft(status: .habit), named: "Run")
        _ = try await store.apply([.mark(.done, on: today)], to: habit)
        _ = try await store.rename(habit, to: "Jog", dependents: [])
        #expect(try text().contains("- [x] Jog 📅 \(today.isoString) 🆔 \(habit.id.value)"))
        #expect(try await store.load().tasks.first?.marks[today] == .done)
    }

    // MARK: - Repeats and what was missed

    private func weekly(_ days: [Weekday], from start: LocalDate) -> RecurrenceRule {
        RecurrenceRule(startDate: start, startTime: nil, frequency: .weekly, interval: 1, byDay: days.map { RecurrenceWeekday(weekday: $0, ordinal: nil) },
                       byMonthDay: [], byMonth: [], count: nil, untilDate: nil, untilTime: nil, weekStart: .monday)
    }

    private func habitDraft(_ rule: RecurrenceRule, times: [LocalTime] = []) -> NoteDraft {
        NoteDraft(status: .habit, changes: [.recurrence(rule), .reminderTimes(times)])
    }

    private func line(of name: String) throws -> String? {
        try text().components(separatedBy: "\n").first { $0.hasPrefix("- [ ] \(name) ") }
    }

    /// Everything before the line's own section heading ends there: which section a line stands in.
    private func section(of name: String) throws -> String? {
        var current: String?
        for line in try text().components(separatedBy: "\n") {
            if line.hasPrefix("## ") { current = String(line.dropFirst(3)) }
            if line.hasPrefix("- [ ] \(name) ") { return current }
        }
        return nil
    }

    @Test func aHabitNotOfTodayWaitsInSoonOnItsNearestDayWithItsRuleAndTime() async throws {
        let store = store()
        let other = today.adding(days: 2).weekday
        _ = try await store.create(habitDraft(weekly([other], from: today), times: [LocalTime(hour: 9, minute: 30)!]), named: "Gym")
        try await store.mirror(DayMirror(sections: [], timed: [:]))
        let line = try #require(try line(of: "Gym"))
        #expect(try section(of: "Gym") == "Next actions")
        #expect(line.contains("📅 \(today.adding(days: 2).isoString) 🕐 09:30"))
        #expect(line.contains("🔁 every-"))
    }

    @Test func aHabitClosedTodayStaysOnItsLiveLine() async throws {
        let store = store()
        let daily = RecurrenceRule(startDate: today, startTime: nil, frequency: .daily, interval: 1, byDay: [], byMonthDay: [], byMonth: [],
                                   count: nil, untilDate: nil, untilTime: nil, weekStart: .monday)
        let habit = try await store.create(habitDraft(daily), named: "Read")
        _ = try await store.apply([.mark(.done, on: today)], to: habit)
        try await store.mirror(DayMirror(sections: [.init(title: "Day", names: ["Read"])], timed: [:]))
        #expect(try text().contains("- [x] Read 📅 \(today.isoString)"))
        #expect(try await store.filedTasks().isEmpty)
    }

    /// A day later what was missed keeps its date (a deadline), loses the time it was meant for and is marked overdue.
    @Test func aTaskMissedAtItsTimeIsCarriedWithoutItAndMarked() async throws {
        let yesterday = today.adding(days: -1)
        try write("## Today\n- [ ] Call 📅 \(yesterday.isoString) ⏰ 14:00 🆔 c1\n- [ ] Plain 📅 \(yesterday.isoString) 🆔 p1\n")
        let tasks = try await store().load().tasks
        let call = try #require(tasks.first { $0.name == "Call" })
        let plain = try #require(tasks.first { $0.name == "Plain" })
        #expect(call.isOverdue && call.due == TaskDue(day: yesterday) && !call.isInTodayPool && call.alarms.isEmpty)
        #expect(plain.isOverdue && plain.due == TaskDue(day: yesterday) && !plain.isInTodayPool)
        #expect(try text().contains("- [ ] Call 📅 \(yesterday.isoString) 🕰️\n"))
    }

    @Test func aMissedHabitWithoutADayNowIsCarriedOverdueWithNoTimes() async throws {
        let store = store()
        let yesterday = today.adding(days: -1)
        let rule = weekly([yesterday.weekday], from: yesterday)
        let habit = try await store.create(habitDraft(rule, times: [LocalTime(hour: 8, minute: 0)!]), named: "Gym")
        try write("## Today\n- [ ] Gym 📅 \(yesterday.isoString) ⏰ 08:00 🔁 every-x 🆔 \(habit.id.value)\n")
        let loaded = try #require(try await store.load().tasks.first)
        #expect(loaded.isOverdue && loaded.habitTimes.isEmpty)
        let carried = try #require(try line(of: "Gym"))
        #expect(carried.contains("📅 \(today.isoString)") && carried.contains("🕰️") && !carried.contains("08:00"))
        #expect(!loaded.reminderTimes.isEmpty, "its settings stay")
    }

    @Test func aMissedHabitWithADayNowJustStartsAnew() async throws {
        let store = store()
        let yesterday = today.adding(days: -1)
        let daily = RecurrenceRule(startDate: yesterday, startTime: nil, frequency: .daily, interval: 1, byDay: [], byMonthDay: [], byMonth: [],
                                   count: nil, untilDate: nil, untilTime: nil, weekStart: .monday)
        let habit = try await store.create(habitDraft(daily), named: "Read")
        try write("## Next actions\n- [ ] First\n- [ ] Read 📅 \(yesterday.isoString) ⏰ 08:00 🆔 \(habit.id.value)\n- [ ] Last\n")
        let tasks = try await store.load().tasks.inStoreOrder
        let loaded = try #require(tasks.first { $0.name == "Read" })
        #expect(!loaded.isOverdue && loaded.nextLine?.day == today)
        #expect(Set(tasks.map(\.name)) == ["First", "Read", "Last"])
    }

    @Test(arguments: [
        (RecurrenceFrequency.daily, 1, [String](), [Int](), "every-day"),
        (.daily, 6, [], [], "every-6-days"),
        (.monthly, 1, [], [-1], "every-last-day-of-month"),
        (.monthly, 1, [], [15], "every-15-of-month")
    ])
    func aRuleSaysItselfInOneWord(frequency: RecurrenceFrequency, interval: Int, days: [String], monthDays: [Int], expected: String) {
        let rule = RecurrenceRule(startDate: nil, startTime: nil, frequency: frequency, interval: interval, byDay: [], byMonthDay: monthDays,
                                  byMonth: [], count: nil, untilDate: nil, untilTime: nil, weekStart: .monday)
        #expect(RepeatTag.text(of: rule) == expected)
    }

    @Test func weekdaysAndLastWeekdaySayThemselves() {
        let week = weekly([.saturday, .monday], from: today)
        #expect(RepeatTag.text(of: week) == "every-mon-sat")
        let last = RecurrenceRule(startDate: nil, startTime: nil, frequency: .monthly, interval: 1, byDay: [RecurrenceWeekday(weekday: .saturday, ordinal: -1)],
                                  byMonthDay: [], byMonth: [], count: nil, untilDate: nil, untilTime: nil, weekStart: .monday)
        #expect(RepeatTag.text(of: last) == "every-last-sat-of-month")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> String {
        lock.withLock {
            value += 1
            return "id\(value)"
        }
    }
}

/// Alarms: in a task's line, and in a habit's file for each of its times.
struct AlarmFormatTests {
    private let format = TestConfig.decode(TaskFileFormat.self, "task-file.json")

    @Test func aLineKeepsItsAlarmAndSound() throws {
        var entry = TaskEntry(name: "Dentist")
        entry.time = LocalTime("10:00")
        entry.alarm = "chime"
        let line = entry.line(format: format)
        #expect(line.contains("⏰ 10:00 🎵 chime"))
        #expect(TaskEntry(line: line, format: format)?.alarm == "chime")
    }

    @Test func theDefaultSoundIsAWordInTheLineAndNilInTheApp() throws {
        var entry = TaskEntry(name: "Dentist")
        var task = TaskItem(id: TaskID("1"), name: "Dentist", status: .thisWeek)
        task.alarms = [TimeAlarm()]
        entry.update(from: task, format: format)
        #expect(entry.alarm == format.alarmDefaultSound)
        #expect(entry.item(in: .soon, parentName: nil, order: nil, format: format).alarms == [TimeAlarm()])
    }

}
