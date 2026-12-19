import Foundation

/// A habit's one open line, in Next actions: on today on a day it comes up and is not closed, otherwise on the nearest
/// day its rule has. The settings stay in its JSON file; the line says what stands for the nearest day (`docs/BACKEND.md`).
extension TaskFileStore {
    func reconcileArchive(for file: HabitFile, snapshot: inout Snapshot) {
        if file.isArchived {
            guard place(of: file.id, in: snapshot.document)?.section != .archive else { return }
            let line = removeHabitLine(file.id, from: &snapshot.document)
            var entry = habitLine(file, item: habit(of: file, snapshot: snapshot), date: nil, time: nil)
            entry.children = line?.children ?? []
            collectLinkedChildren(of: &entry, from: &snapshot.document)
            snapshot.document.insert(entry, into: .archive)
        } else if let archived = snapshot.document.remove(in: .archive, where: { $0.id == file.id }) {
            snapshot.document.insert(archived.entry, into: .soon)
        }
    }

    /// The habit's rule as a schedule; nil for what has no line: archived, a subtask, or a rule the app cannot read.
    func schedule(of file: HabitFile, snapshot: Snapshot) -> (item: TaskItem, schedule: TaskSchedule)? {
        guard !file.isArchived, file.parent == nil else { return nil }
        let item = habit(of: file, snapshot: snapshot)
        guard item.recurrence != nil else { return nil }
        let days = DayBoundary(calendar: .current, boundary: .midnight)
        return (item, TaskOccurrence(days: days).schedule(of: item))
    }

    /// The day has turned over a habit's open line. On a day its rule has again the line just starts anew (the mirror writes
    /// it); otherwise what was left undone stands in today's pool, with no time and marked overdue, until it is done or
    /// its rule's next day comes.
    func carryMissedHabits(_ snapshot: inout Snapshot, to day: LocalDate) {
        for file in snapshot.habits.values {
            guard let line = snapshot.document.openLine(of: file.id), let date = logicalDay(of: line), date < day else { continue }
            guard let (item, schedule) = schedule(of: file, snapshot: snapshot) else { continue }
            let comesUp = item.habit.showInToday && !isClosed(item, on: day)
            let occursToday = schedule.occurs(on: day)
            let carried = comesUp && !occursToday && !isClosed(item, on: date)
            let first = comesUp && (occursToday || carried) ? day : day.adding(days: 1)
            let next = carried ? day : schedule.recurrence?.firstDay(onOrAfter: first)
            guard let next else {
                removeHabitLine(file.id, from: &snapshot.document)
                continue
            }
            var replacement = habitLine(file, item: item, date: next, time: carried ? nil : file.reminderTimes.first, isOverdue: carried)
            replacement.children = line.children
            snapshot.document.update(id: file.id) { $0 = replacement }
        }
    }

    /// The line a habit has for `date`, at `time`.
    func habitLine(_ file: HabitFile, item: TaskItem, date: LocalDate?, time: LocalTime?, isOverdue: Bool = false) -> TaskEntry {
        var entry = TaskEntry(name: file.name)
        entry.id = file.id
        entry.date = date
        entry.time = time
        entry.zone = time == nil ? nil : file.timeZone
        entry.isHigh = file.isHighPriority
        entry.feel = file.feel
        entry.routine = file.options.timeOfDay?.rawValue
        entry.repeats = item.recurrence.map(RepeatTag.text)
        entry.isOverdue = isOverdue
        if let time, let alarm = file.alarms?.first(where: { $0.time == time }) {
            entry.alarm = alarm.sound ?? format.alarmDefaultSound
        }
        return entry
    }

    /// Whether the habit's day is over: closed by its marks.
    func isClosed(_ item: TaskItem, on day: LocalDate) -> Bool {
        item.isDone(on: day)
    }

    /// The habits with no line in today's look wait in Next actions, each on the nearest day after today its rule has: today is
    /// closed, skipped or not theirs. One taken out of today (`skipped`) with no day of its own tomorrow stands in tomorrow's pool,
    /// with no time and marked overdue, as what the day leaves unfinished does.
    func waitingHabitLines(except placed: Set<String>, skipped: [String], snapshot: Snapshot, today day: LocalDate) -> [TaskEntry] {
        let tomorrow = day.adding(days: 1)
        return snapshot.habits.values.sorted { $0.name < $1.name }.compactMap { file in
            guard !placed.contains(file.id), let (item, schedule) = schedule(of: file, snapshot: snapshot) else { return nil }
            let next = schedule.recurrence?.firstDay(onOrAfter: tomorrow)
            if next != tomorrow, skipped.containsNoteName(file.name), !isClosed(item, on: day) {
                return habitLine(file, item: item, date: tomorrow, time: nil, isOverdue: true)
            }
            return next.map { habitLine(file, item: item, date: $0, time: file.reminderTimes.first) }
        }
    }
}

extension TaskFileStore: TaskOrdering {
    /// The lines of `ids` take the places they have between them in the order given; every other line stays where it is.
    func reorder(_ ids: [TaskID]) async throws -> [TaskItem] {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            gatherSubtasks(&snapshot.document, habits: Set(snapshot.habits.keys))
            let rank = Dictionary(ids.enumerated().map { ($1.value, $0) }, uniquingKeysWith: { first, _ in first })

            func reorderSiblings(_ entries: inout [TaskEntry]) {
                let places = entries.indices.filter { entries[$0].id.flatMap { rank[$0] } != nil }
                let ordered = places.map { entries[$0] }.sorted {
                    ($0.id.flatMap { rank[$0] } ?? .max) < ($1.id.flatMap { rank[$0] } ?? .max)
                }
                for (place, entry) in zip(places, ordered) { entries[place] = entry }
                for index in entries.indices { reorderSiblings(&entries[index].children) }
            }

            for section in snapshot.document.sections.indices {
                guard let kind = snapshot.document.sections[section].kind, kind != .done, kind != .trash else { continue }
                for group in snapshot.document.sections[section].groups.indices {
                    reorderSiblings(&snapshot.document.sections[section].groups[group].entries)
                }
            }
            try await write(snapshot.document, basedOn: snapshot, root: root, tracksLocalEdit: true)
            snapshot.indexNames()
            return items(of: snapshot)
        }
    }
}
