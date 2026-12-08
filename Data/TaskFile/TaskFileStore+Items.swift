import Foundation

/// Writing items: a task is its line, a habit its JSON file and its lines in Done.
extension TaskFileStore {
    func apply(_ changes: [TaskEdit], to task: TaskItem) async throws -> TaskWriteResult {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if var file = snapshot.habits[id] {
                var updated = habit(of: file, snapshot: snapshot).applying(changes)
                updated.timeEstimate = rules.estimateMinutes(updated.timeEstimate)
                file.update(from: updated)
                snapshot.document.forEachOpenLine { entry, _ in
                    if entry.id == id { entry.estimate = file.timeEstimate }
                }
                for case .addProject(let name) in changes { file.parent = snapshot.id(ofName: name) }
                for case .mark(let mark, let day) in changes { snapshot.document.setMark(mark, on: day, habit: id, name: file.name) }
                for case .habitQuantity(let amount, let day) in changes {
                    snapshot.document.setQuantity(amount, on: day, habit: id, name: file.name)
                }
                try write(file, root: root)
                try write(snapshot.document, root: root)
                snapshot.habits[id] = file
                var written = habit(of: file, snapshot: snapshot)
                written.storeOrder = storeOrder(of: id, in: snapshot)
                return TaskWriteResult(task: written, hadConflict: false)
            }
            try update(id: id, name: task.name, changes: changes, in: &snapshot)
            try write(snapshot.document, root: root)
            snapshot.indexNames()
            return TaskWriteResult(task: try current(id: id, name: task.name, snapshot: snapshot), hadConflict: false,
                                   subtasks: subtasks(under: id, snapshot: snapshot))
        }
    }

    /// The task on its line: in place while it stays in its section under its parent, otherwise moved with its subtasks.
    private func update(id: String, name: String, changes: [TaskEdit], in snapshot: inout Snapshot) throws {
        let was = try current(id: id, name: name, snapshot: snapshot)
        var updated = TodayPool.settled(was.applying(changes), was: was, changes: changes, today: today(), boundary: boundary())
        updated.timeEstimate = rules.estimateMinutes(updated.timeEstimate)
        guard let place = place(of: id, in: snapshot.document) else { throw TaskStoreError.fileMissing(name) }
        let target = TaskSection.of(updated, current: place.section)
        let parent = updated.projects.first.flatMap(snapshot.id(ofName:))
        let order = changes.compactMap { change -> Int?? in if case .subtaskOrder(let value) = change { value } else { nil } }.last
        let day = parent.flatMap { followedDay(of: $0, in: snapshot.document) }
        // A date taken off a subtask of a dated parent takes it out from under it: there it would just follow again.
        let goesOut = updated.due == nil && day != nil
        if target == place.section, parent == place.parent ?? place.tag, order == nil, !(goesOut && place.parent != nil) {
            snapshot.document.update(id: id) { line in
                line.update(from: updated, format: format)
                if place.parent != nil { line.leaveDate(to: day) }
            }
            return
        }
        guard var taken = snapshot.document.remove(where: { $0.id == id })?.entry else { throw TaskStoreError.fileMissing(name) }
        taken.update(from: updated, format: format)
        taken.parent = nil
        if let parent {
            var nested = taken
            nested.leaveDate(to: day)
            if !goesOut, self.place(of: parent, in: snapshot.document)?.section == target,
               snapshot.document.insert(nested, under: parent, at: order.flatMap { $0 }) { return }
            taken.parent = parent
        }
        snapshot.document.insert(taken, into: target)
    }

    /// The item as its line has it now, with its place among the lines (the pool's order).
    private func current(id: String, name: String, snapshot: Snapshot) throws -> TaskItem {
        guard let place = place(of: id, in: snapshot.document) else { throw TaskStoreError.fileMissing(name) }
        var task = item(place.entry, in: place.section, parent: place.parentEntry, index: place.index, snapshot: snapshot)
        task.storeOrder = storeOrder(of: id, in: snapshot)
        return task
    }

    func place(of id: String, in document: TaskDocument)
        -> (entry: TaskEntry, section: TaskSection, parentEntry: TaskEntry?, parent: String?, tag: String?, index: Int)? {
        var found: (TaskEntry, TaskSection, TaskEntry?, String?, String?, Int)?
        document.walk { entry, section, parent, index in
            if found == nil, entry.id == id { found = (entry, section, parent, parent?.id, entry.parent, index) }
        }
        return found
    }

    /// A new line or a new habit with every field of the draft and its text, under a free name.
    func create(_ draft: NoteDraft, named name: String) async throws -> TaskItem {
        guard nameProblem(in: name) == nil else { throw TaskStoreError.invalidName(name) }
        return try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let final = UniqueName.free(name) { snapshot.isTaken($0) }
            // Only what repeats keeps an id in the file; a plain task goes by its line.
            let id = draft.note.isHabit ? makeID() : TaskLineIDs.open(final)
            var note = TodayPool.settled(draft.note, was: nil, changes: [], today: today(), boundary: boundary())
            note.name = final
            note.id = TaskID(id)
            note.timeEstimate = rules.estimateMinutes(note.timeEstimate)
            let parent = note.projects.first.flatMap(snapshot.id(ofName:))
            let day = parent.flatMap { followedDay(of: $0, in: snapshot.document) }
            if note.isHabit {
                // A repeat with no day of its own starts from today: its first day is the nearest one that fits.
                note.recurrence = note.recurrence.map { $0.startDate == nil ? $0.starting(today()) : $0 }
                let file = HabitFile(id: id, item: note, parent: parent, note: draft.body)
                try write(file, root: root)
                snapshot.habits[id] = file
                snapshot.indexNames()
                return habit(of: file, snapshot: snapshot)
            }
            // A subtask without a date stands on its parent's day, so it goes where the parent is, in today's pool too.
            if note.due == nil, let day { note.due = TaskDue(day: day) }
            if let parent, place(of: parent, in: snapshot.document)?.entry.inTodayPool == true { note.isInTodayPool = true }
            var entry = TaskEntry(name: final)
            entry.id = id
            entry.writesID = false
            entry.update(from: note, format: format)
            entry.note = Self.lines(of: draft.body)
            let target = TaskSection.of(note, current: .soon)
            if let parent {
                var nested = entry
                nested.leaveDate(to: day)
                if place(of: parent, in: snapshot.document)?.section == target,
                   snapshot.document.insert(nested, under: parent, at: note.subtaskOrder) {
                    try write(snapshot.document, root: root)
                    snapshot.indexNames()
                    return try current(id: id, name: final, snapshot: snapshot)
                }
                entry.parent = parent
            }
            snapshot.document.insert(entry, into: target, atTop: true)
            try write(snapshot.document, root: root)
            snapshot.indexNames()
            return try current(id: id, name: final, snapshot: snapshot)
        }
    }

    /// Items refer to each other by ids, so the others keep following it (`dependents` need nothing).
    func rename(_ task: TaskItem, to newName: String, dependents: [TaskItem]) async throws -> TaskItem {
        guard nameProblem(in: newName) == nil else { throw TaskStoreError.invalidName(newName) }
        return try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if snapshot.isTaken(newName, except: id) { throw TaskStoreError.nameTaken(newName) }
            func rename(_ entries: inout [TaskEntry]) {
                for index in entries.indices {
                    if entries[index].id == id { entries[index].name = newName }
                    rename(&entries[index].children)
                }
            }
            // A habit's days in Done keep the name they were done under: they go by the id.
            let isHabit = snapshot.habits[id] != nil
            for section in snapshot.document.sections.indices where !(isHabit && snapshot.document.sections[section].kind == .done) {
                for group in snapshot.document.sections[section].groups.indices { rename(&snapshot.document.sections[section].groups[group].entries) }
            }
            if var file = snapshot.habits[id] {
                file.name = newName
                try write(file, root: root)
                snapshot.habits[id] = file
            } else if place(of: id, in: snapshot.document) == nil {
                throw TaskStoreError.fileMissing(task.name)
            }
            try write(snapshot.document, root: root)
            var result = task
            result.name = newName
            if snapshot.habits[id] == nil { result.id = TaskID(TaskLineIDs.open(newName)) }
            return result
        }
    }

    func text(of task: TaskItem) async throws -> String {
        try await location.withRoot { root in
            let snapshot = try await read(root: root)
            if let file = snapshot.habits[task.id.value] { return file.note }
            guard let entry = snapshot.document.entry(id: task.id.value) else { throw TaskStoreError.fileMissing(task.name) }
            return entry.note.joined(separator: "\n")
        }
    }

    func setText(_ text: String, of task: TaskItem) async throws -> TaskWriteResult {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if var file = snapshot.habits[id] {
                file.note = text
                try write(file, root: root)
                return TaskWriteResult(task: task, hadConflict: false)
            }
            guard snapshot.document.update(id: id, { $0.note = Self.lines(of: text) }) else { throw TaskStoreError.fileMissing(task.name) }
            try write(snapshot.document, root: root)
            return TaskWriteResult(task: task, hadConflict: false)
        }
    }

    static func lines(of text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .newlines)
        return trimmed.isEmpty ? [] : trimmed.components(separatedBy: "\n")
    }

    // MARK: - Done

    /// To the top of Done, with its subtasks.
    func fileAway(_ task: TaskItem) async throws -> TaskItem {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            guard var taken = snapshot.document.remove(where: { $0.id == task.id.value })?.entry else { throw TaskStoreError.fileMissing(task.name) }
            taken.box = .done
            taken.completed = taken.completed ?? today()
            taken.isOverdue = false
            snapshot.document.insert(taken, into: .done, atTop: true)
            try write(snapshot.document, root: root)
            var filed = task
            filed.status = .done
            filed.completedDate = taken.completed
            TaskLineIDs.assign(to: &snapshot.document, habits: Set(snapshot.habits.keys))
            if let line = snapshot.document.newest(named: taken.name, in: .done) { filed.id = TaskID(line) }
            return filed
        }
    }

    func filedTasks() async throws -> [TaskItem] {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            snapshot.indexNames()
            var tasks: [TaskItem] = []
            snapshot.document.walk { entry, section, parent, index in
                guard section == .done, let id = entry.id, snapshot.habits[id] == nil else { return }
                tasks.append(item(entry, in: section, parent: parent, index: index, snapshot: snapshot))
            }
            return tasks
        }
    }

    /// Back into Next actions, open; a name taken meanwhile gets a number.
    func unfile(_ task: TaskItem) async throws -> TaskItem {
        try await location.withRoot { root in
            var snapshot = try await read(root: root)
            guard var taken = snapshot.document.remove(where: { $0.id == task.id.value })?.entry else { throw TaskStoreError.fileMissing(task.name) }
            snapshot.indexNames()
            taken.name = UniqueName.free(taken.name) { snapshot.isTaken($0) }
            taken.box = .open
            taken.completed = nil
            taken.id = TaskLineIDs.open(taken.name)
            snapshot.document.insert(taken, into: .soon)
            try write(snapshot.document, root: root)
            snapshot.indexNames()
            return try current(id: TaskLineIDs.open(taken.name), name: taken.name, snapshot: snapshot)
        }
    }
}
