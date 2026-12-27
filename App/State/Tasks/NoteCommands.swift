import Foundation

/// What the user does to a task or habit as a whole: marks and statuses, a new note (with its subtasks), a rename (the
/// notes that refer to it, the settings and today's state follow), a delete, the subtasks' order, the link to the app
/// its store belongs to. Field edits go through `NoteWriter`.
@MainActor
final class NoteCommands {
    private let tasks: TaskState
    private let writer: NoteWriter
    private let texts: NoteTextEditor
    private let store: TaskStore
    private let links: ExternalLinking?
    private let backups: BackupPolicy
    private let settings: SettingsController
    private let day: DayStateController
    private let sections: DaySectionsController
    private let derived: DerivedStatePublisher
    private let appEvents: AppEventSink
    private let placements: DayCommands

    init(tasks: TaskState, writer: NoteWriter, texts: NoteTextEditor, store: TaskStore, links: ExternalLinking?,
         backups: BackupPolicy, settings: SettingsController, day: DayStateController, sections: DaySectionsController,
         derived: DerivedStatePublisher, appEvents: AppEventSink, placements: DayCommands) {
        self.tasks = tasks
        self.writer = writer
        self.texts = texts
        self.store = store
        self.links = links
        self.backups = backups
        self.settings = settings
        self.day = day
        self.sections = sections
        self.derived = derived
        self.appEvents = appEvents
        self.placements = placements
    }

    // MARK: - Marks and statuses

    /// A mark from a menu (`nil`: Unmark) for `day` (habit page, notifications) or today. Done on a habit goes on to
    /// Twice for a twice-a-day habit already done (`HabitMarking.menuDone`).
    func markFromMenu(_ name: String, as mark: HabitMark?, on day: LocalDate?) async -> Bool {
        guard let task = tasks.task(named: name) else { return false }
        let today = self.day.context().today
        let chosen = mark == .done && task.isHabit
            ? HabitMarking.menuDone(current: task.mark(on: day ?? today), twiceADay: task.isTwiceADay) : mark
        return await writer.write(task, TaskMarking(today: today).changes(marking: task, as: chosen, on: day))
    }

    /// Tap on a habit's day: none → Done (→ Twice) → none.
    func cycleHabit(_ name: String, on day: LocalDate) async {
        await markHabit(name, on: day) { habit in HabitMarking.next(after: habit.mark(on: day), twiceADay: habit.isTwiceADay) }
    }

    func setHabitMark(_ name: String, on day: LocalDate, to mark: HabitMark?) async {
        await markHabit(name, on: day) { _ in mark }
    }

    func setHabitQuantity(_ name: String, on date: LocalDate, to amount: Int?) async -> Bool {
        guard date <= day.context().today else { return false }
        return await writer.edit(name) { habit in
            guard habit.isHabit, let quantity = habit.habit.quantityTracking,
                  amount.map(quantity.accepts) ?? true else { return [] }
            let entry = amount.map(HabitQuantityEntry.amount)
            return habit.quantityEntry(on: date) == entry ? [] : [.habitQuantity(entry, on: date)]
        }
    }

    /// A button on a delivered notification of a habit: the second Done of a day with two reminders is Twice.
    func markFromNotification(_ name: String, pressed: HabitMark, on day: LocalDate) async {
        await markHabit(name, on: day) { habit in
            HabitMarking.notificationMark(pressed, current: habit.dayMark(on: day), twiceADay: habit.isTwiceADay)
        }
    }

    /// The new mark is chosen from the habit as the previous edit left it; a day still to come is not marked.
    private func markHabit(_ name: String, on day: LocalDate, mark: @escaping (TaskItem) -> HabitMark?) async {
        let today = self.day.context().today
        guard day <= today else { return }
        await writer.edit(name) { habit in TaskMarking(today: today).changes(marking: habit, as: mark(habit), on: day) }
    }

    /// The one way to change a status (archive, restore, promote, the review, the page): `TaskMarking` decides the edits,
    /// so leaving done always drops the day of completion.
    @discardableResult
    func setStatus(_ status: TaskStatus, of name: String) async -> Bool {
        guard let task = tasks.task(named: name) else { return false }
        return await writer.write(task, TaskMarking(today: day.context().today).changes(setting: status, on: task))
    }

    /// `announcing`: the banner says so (an action offering Undo has a banner of its own). False when nothing was written.
    @discardableResult
    func archive(_ name: String, announcing: Bool = true) async -> Bool {
        guard await setStatus(.archived, of: name) else { return false }
        if announcing { appEvents.send(.archived(name)) }
        return true
    }

    /// An archived note back among the active ones (`TaskItem.statusOutOfArchive`).
    func restoreFromArchive(_ name: String) async {
        guard let task = tasks.task(named: name), task.isArchived else { return }
        await setStatus(task.statusOutOfArchive, of: name)
    }

    /// A done task back in Soon (Return in the Done list): reopened, as Unmark does.
    func returnToSoon(_ name: String) async {
        guard let task = tasks.task(named: name), !task.isHabit, task.status == .done else { return }
        if await setStatus(.thisWeek, of: name) { appEvents.send(.returned(name)) }
    }

    /// A task of the done folder back among the active ones, in Soon (the store reopens it).
    func returnFiled(_ id: TaskID) async {
        guard let task = tasks.filedTask(id) else { return }
        do {
            let back = try await store.unfile(task)
            tasks.removeFiled(task)
            tasks.written(back)
            appEvents.send(.returned(back.name))
        } catch {
            appEvents.send(.failure(AppFailure(error)))
        }
        await derived.publish()
    }

    // MARK: - New notes and subtasks

    /// What is wrong with a name a note is about to get; nil for a name it can take.
    func nameProblem(in name: String) -> NoteNameProblem? {
        store.nameProblem(in: name)
    }

    /// A new habit: daily from today, shown in Today and in the color the settings say.
    func newHabitDraft() -> NoteDraft {
        let habits = settings.settings.habits
        return .newHabit(startingOn: day.context().today, showInToday: habits.showNewHabitsInToday, color: habits.newHabitColor)
    }

    /// The new-item page a "+" opens (`seed`), with a fresh task draft and a fresh habit draft behind its slider.
    func newItemPage(_ seed: NewItemSeed) -> NewItemPage {
        NewItemPage(seed: seed, taskDraft: .newTask, habitDraft: newHabitDraft(), today: day.context().today)
    }

    /// The new-item page is left: its note is created (none for a page left untouched), or the user is told why
    /// its name cannot be used. `unnamed`: the name of a note whose name was left empty. True once the page is done with.
    func create(from page: NewItemPage, unnamed: String) async -> Bool {
        await createNote(from: page, unnamed: unnamed) != nil
    }

    /// The note the page makes, by its final name; nil for a page left untouched or a name a note cannot take.
    func createNote(from page: NewItemPage, unnamed: String) async -> String? {
        if let problem = page.nameProblem(nameProblem(in:)) {
            appEvents.send(.nameRejected(problem, name: page.name))
            return nil
        }
        guard let creation = page.creation(unnamed: unnamed, rules: nameProblem(in:)) else { return nil }
        return await create(creation.draft, named: creation.name, at: page.placement)
    }

    /// Creates the note of a draft (a task or a habit) with all its fields, its text and its subtasks (each a note of its
    /// own linked to its parent), at the pool's spot a dragged "+" left (`placement`). Returns the final name.
    func create(_ draft: NoteDraft, named name: String, at placement: NewItemPlacement? = nil) async -> String? {
        var draft = draft
        // A subtask made in a list stands in its parent's list.
        if case .subtask(let parent, _, _) = placement, let level = tasks.task(named: parent)?.status, TaskStatus.open.contains(level),
           draft.note.status != level, !draft.note.isHabit {
            draft.apply([.status(level)])
        }
        do {
            let order = placement?.listOrder(named: NewItemPlacement.gap) ?? placement?.poolOrder(named: NewItemPlacement.gap) ?? []
            let positioned = store as? PositionedTaskWriting
            let created: TaskItem
            if let positioned {
                if case .pool(_, let section, let date) = placement, date == day.context().today, !draft.note.isHabit {
                    draft.apply([.poolSection(placements.poolTag(for: section, on: date))])
                }
                let result = try await positioned.create(draft, named: name, order: order)
                created = result.task
                tasks.written(result.orderedItems ?? [created])
            } else {
                created = try await store.create(draft, named: name)
                tasks.created(created)
            }
            for subtask in draft.subtaskNames.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !subtask.isEmpty {
                try await createSubtask(subtask, of: created)
            }
            if positioned == nil, let order = placement?.listOrder(named: created.name) {
                await reorderTasks(order)
            } else if let placement, order.isEmpty || positioned == nil {
                await placements.place(created.name, at: placement)
            }
            appEvents.send(.created(created.name))
            await derived.publish()
            return created.name
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return nil
        }
    }

    /// A subtask of `parent`: a task in its list, on its day, or a repeatable task under a habit (`NoteDraft.subtask(of:)`).
    func addSubtask(_ name: String, to parent: String) async {
        guard let parent = tasks.task(named: parent) else { return }
        do {
            try await createSubtask(name, of: parent)
            await derived.publish()
        } catch {
            appEvents.send(.failure(AppFailure(error)))
        }
    }

    /// A list's rows dragged into a new order: shown at once, and their lines in the store take it.
    func reorderTasks(_ names: [String]) async {
        await writer.reorder(names)
    }

    private func createSubtask(_ name: String, of parent: TaskItem) async throws {
        tasks.created(try await store.create(.subtask(of: parent), named: name))
    }

    // MARK: - Rename and delete

    /// The note goes, and its subtasks with it, all the way down (`SubtaskCascade`), after one backup of them all.
    /// Returns where they lie in the trash (none without a trash); nil when the delete failed. `announcing`: as `archive`.
    @discardableResult
    func delete(_ name: String, announcing: Bool = true) async -> [TrashedNote]? {
        guard let task = tasks.task(named: name) else { return nil }
        let descendants = SubtaskCascade.subtasks(of: task, in: tasks.tasks, change: .deletion)
        let notes = [task] + descendants.filter { task.isHabit || !$0.isHabit }
        var trashed: [TrashedNote]? = []
        do {
            try await backups.backup(notes, reason: "delete")
            if let familyStore = store as? TaskFamilyDeleting {
                if let place = try await familyStore.deleteFamily(task) { trashed?.append(place) }
                notes.forEach(tasks.remove)
                await tasks.reload(from: store)
            } else {
                for note in notes {
                    if let place = try await store.delete(note) { trashed?.append(place) }
                    tasks.remove(note)
                }
            }
            sections.forget(notes.map(\.name))
            if announcing { appEvents.send(.deleted(task.name)) }
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            trashed = nil
        }
        await derived.publish()
        return trashed
    }

    /// A task of the done folder goes to the trash, after a backup. Returns where it lies there (empty: gone for good),
    /// nil when it failed.
    @discardableResult
    func deleteFiled(_ id: TaskID, announcing: Bool = true) async -> [TrashedNote]? {
        guard let task = tasks.filedTask(id) else { return nil }
        do {
            try await backups.backup([task], reason: "delete")
            let place = try await store.delete(task)
            tasks.removeFiled(task)
            if let filed = try? await store.filedTasks() { tasks.setFiled(filed) }
            if announcing { appEvents.send(.deleted(task.name)) }
            return place.map { [$0] } ?? []
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return nil
        }
    }

    /// Renames the note; the store rewrites the tasks that refer to it, and the settings and today's state that name it
    /// follow the new name. What was typed into its text a moment ago is written first.
    @discardableResult
    func rename(_ name: String, to newName: String, didWrite: (() -> Void)? = nil) async -> Bool {
        guard let task = tasks.task(named: name) else { return false }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != name else { return true }
        guard await texts.flush(name) else { return false }
        let dependents = NameReferences.referring(to: name, in: tasks.tasks)
        var renamed = false
        do {
            try await backups.backup([task] + dependents, reason: "rename")
            let result = try await store.rename(task, to: trimmed, dependents: dependents)
            tasks.remove(task)
            let renamedLinks = dependents.map { dependent in
                var updated = dependent
                updated.projects = NameReferences.renaming(dependent.projects, from: name, to: trimmed)
                return updated
            }
            tasks.written([result] + renamedLinks)
            renamed = true
            didWrite?()
            followRename(from: name, to: trimmed)
            appEvents.send(.renamed(trimmed))
        } catch {
            appEvents.send(.failure(AppFailure(error)))
        }
        if renamed { await derived.publish() }
        return renamed
    }

    /// The link that opens the note in the app its store belongs to (Obsidian); nil where the store has none.
    func externalURL(for name: String) async -> URL? {
        guard let task = tasks.task(named: name), let links else { return nil }
        return await links.externalURL(for: task)
    }

    private func followRename(from old: String, to new: String) {
        let rename = { (names: [String]) in NameReferences.renaming(names, from: old, to: new) }
        settings.update {
            $0.habits.order = rename($0.habits.order)
            for part in HabitTimeOfDay.allCases {
                let routine = AppSettings.Habits.routine(part)
                $0.habits[keyPath: routine] = rename($0.habits[keyPath: routine])
            }
        }
        day.followRename(from: old, to: new)
        sections.followRename(from: old, to: new)
    }
}
