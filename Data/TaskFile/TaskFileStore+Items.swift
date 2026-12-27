import Foundation

/// Writing items: a task is its line, a habit its JSON file and its lines in Done.
extension TaskFileStore: PositionedTaskWriting {
    func apply(_ changes: [TaskEdit], to task: TaskItem) async throws -> TaskWriteResult {
        try await apply(changes, to: task, order: [])
    }

    func apply(_ changes: [TaskEdit], to task: TaskItem, order: [String]) async throws -> TaskWriteResult {
        try await writeWithRetry { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if var file = snapshot.habits[id] {
                let latest = habit(of: file, snapshot: snapshot)
                try ensureCompatible(changes, seen: task, latest: latest)
                file.update(from: latest.applying(changes))
                if changes.contains(where: { $0.field == .projects || $0.field == .subtaskOrder }) {
                    let parent = latest.applying(changes).projects.first.flatMap(snapshot.id(ofName:))
                    var line = snapshot.document.remove(where: { $0.id == id && $0.completed == nil })?.entry
                        ?? habitLine(file, item: latest, date: today(), time: file.reminderTimes.first)
                    line.parent = nil
                    let order = latest.applying(changes).subtaskOrder
                    if parent.map({ snapshot.document.insert(line, under: $0, at: order ?? 0) }) != true {
                        line.parent = parent
                        snapshot.document.insert(line, into: .soon, atTop: true)
                    }
                    file.parent = nil
                    file.order = nil
                }
                for case .mark(let mark, let day) in changes { recordHabit(mark, day: day, file: file, snapshot: &snapshot) }
                for case .habitQuantity(let amount, let day) in changes {
                    recordHabit(amount?.mark, quantity: amount, tracksQuantity: true, day: day, file: file, snapshot: &snapshot)
                }
                snapshot.habits[id] = file
                let currentMark = habit(of: file, snapshot: snapshot).dayMark(on: today())
                let completesToday = (currentMark == .done || currentMark == .twice)
                    && latest.dayMark(on: today()) != currentMark
                if completesToday { completeHabitDescendants(of: id, snapshot: &snapshot) }
                try await write(snapshot.document, basedOn: snapshot, root: root,
                                activeFirst: latest.isArchived && !file.isArchived, habit: file)
                snapshot.habits[id] = file
                var written = habit(of: file, snapshot: snapshot)
                written.storeOrder = storeOrder(of: id, in: snapshot)
                return TaskWriteResult(task: written, hadConflict: false, reloadFamily: completesToday)
            }
            let latest = try current(id: id, name: task.name, snapshot: snapshot)
            try ensureCompatible(changes, seen: task, latest: latest)
            try update(id: id, name: task.name, changes: changes, in: &snapshot)
            let completedSubtree = changes.contains { if case .complete = $0 { true } else { false } }
                && place(of: id, in: snapshot.document).map { $0.parent != nil || $0.tag != nil } == true
            if completedSubtree { completeCheckedSubtree(of: id, in: &snapshot) }
            reorderLines(order.compactMap { snapshot.id(ofName: $0).map({ TaskID($0) }) }, in: &snapshot.document)
            let activeFirst = latest.isArchived && place(of: id, in: snapshot.document)?.section != .archive
            try await write(snapshot.document, basedOn: snapshot, root: root, activeFirst: activeFirst, tracksLocalEdit: true)
            snapshot.indexNames()
            return TaskWriteResult(task: try current(id: id, name: task.name, snapshot: snapshot), hadConflict: false,
                                   subtasks: subtasks(under: id, snapshot: snapshot),
                                   orderedItems: items(of: snapshot), reloadFamily: completedSubtree)
        }
    }

    private func ensureCompatible(_ changes: [TaskEdit], seen: TaskItem, latest: TaskItem) throws {
        let overlapping = TaskConflicts.fields(changes, seen: seen, latest: latest)
        let proposed = latest.applying(changes)
        if overlapping.contains(where: { latest.value(of: $0) != proposed.value(of: $0) }) {
            throw TaskStoreError.concurrentEdit(seen.name)
        }
    }

    /// The task on its line: in place while it stays in its section under its parent, otherwise moved with its subtasks.
    private func update(id: String, name: String, changes: [TaskEdit], in snapshot: inout Snapshot) throws {
        let was = try current(id: id, name: name, snapshot: snapshot)
        var updated = TodayPool.settled(was.applying(changes), was: was, changes: changes, today: today(), boundary: boundary())
        guard let place = place(of: id, in: snapshot.document) else { throw TaskStoreError.fileMissing(name) }
        let parent = updated.projects.first.flatMap(snapshot.id(ofName:))
        let parentSection = parent.flatMap { self.place(of: $0, in: snapshot.document)?.section }
        let target = updated.status == .done ? parentSection ?? place.section : TaskSection.of(updated, current: place.section)
        let order = changes.compactMap { change -> Int?? in if case .subtaskOrder(let value) = change { value } else { nil } }.last
        // The inherited day is a view of the parent. Only an explicit date edit belongs on this line.
        if place.entry.date == nil, !changes.contains(where: { $0.field == .due }) { updated.due = nil }
        let movesToTop = updated.status != .done && changes.contains { $0.field == .due || $0.isTodayPool || $0.field == .poolSection }
            && (updated.due != was.due || updated.isInTodayPool != was.isInTodayPool || updated.poolSection != was.poolSection)
            && place.parent == nil
        let parentLine = parent.flatMap { self.place(of: $0, in: snapshot.document)?.entry }
        let leavesParentPool = updated.status != .done && changes.contains(where: \.isTodayPool)
            && parentLine?.inTodayPool == true && !updated.isInTodayPool
        let returnsToParent = place.parent == nil && parent != nil && parentSection == target && !leavesParentPool
        if target == place.section, parent == place.parent ?? place.tag, order == nil,
           !movesToTop, !returnsToParent, !leavesParentPool {
            snapshot.document.update(id: id) { line in
                line.update(from: updated, format: format)
            }
            return
        }
        guard var taken = snapshot.document.remove(where: { $0.id == id })?.entry else { throw TaskStoreError.fileMissing(name) }
        taken.update(from: updated, format: format)
        if updated.status == .done { collectLinkedChildren(of: &taken, from: &snapshot.document) }
        taken.parent = nil
        if let parent {
            if !leavesParentPool, parentSection == target,
               snapshot.document.insert(taken, under: parent, at: updated.status == .done ? nil : order.map { $0 ?? 0 } ?? 0) { return }
            taken.parent = parent
        }
        snapshot.document.insert(taken, into: target, atTop: true)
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
        try await create(draft, named: name, order: []).task
    }

    func create(_ draft: NoteDraft, named name: String, order: [String]) async throws -> TaskWriteResult {
        guard nameProblem(in: name) == nil else { throw TaskStoreError.invalidName(name) }
        return try await location.withRoot { root in
            var snapshot = try await read(root: root)
            let final = UniqueName.free(name) { snapshot.isTaken($0) }
            // Only what repeats keeps an id in the file; a plain task goes by its line.
            let id = draft.note.isHabit ? makeID() : TaskLineIDs.open(final)
            let explicitSection = draft.note.poolSection.map { [TaskEdit.poolSection($0)] } ?? []
            var note = TodayPool.settled(draft.note, was: nil, changes: explicitSection, today: today(), boundary: boundary())
            note.name = final
            note.id = TaskID(id)
            let parent = note.projects.first.flatMap(snapshot.id(ofName:))
            if note.isHabit {
                // A repeat with no day of its own starts from today: its first day is the nearest one that fits.
                note.recurrence = note.recurrence.map { $0.startDate == nil ? $0.starting(today()) : $0 }
                let file = HabitFile(id: id, item: note, parent: nil, note: draft.body)
                snapshot.habits[id] = file
                snapshot.historyIDs.insert(id)
                let first = schedule(of: file, snapshot: snapshot)?.schedule.recurrence?.firstDay(onOrAfter: today())
                var line = habitLine(file, item: note, date: first, time: file.reminderTimes.first)
                if let parent {
                    if !snapshot.document.insert(line, under: parent, at: note.subtaskOrder ?? 0) {
                        line.parent = parent
                        snapshot.document.insert(line, into: .soon, atTop: true)
                    }
                } else {
                    snapshot.document.insert(line, into: .soon, atTop: true)
                }
                try await write(snapshot.document, basedOn: snapshot, root: root, habit: file)
                snapshot.indexNames()
                return TaskWriteResult(task: habit(of: file, snapshot: snapshot), hadConflict: false,
                                       orderedItems: items(of: snapshot))
            }
            if let parent, place(of: parent, in: snapshot.document)?.entry.inTodayPool == true { note.isInTodayPool = true }
            var entry = TaskEntry(name: final)
            entry.id = id
            entry.writesID = false
            entry.update(from: note, format: format)
            entry.note = Self.lines(of: draft.body)
            let target = TaskSection.of(note, current: .soon)
            if let parent {
                if place(of: parent, in: snapshot.document)?.section == target,
                   snapshot.document.insert(entry, under: parent, at: note.subtaskOrder) {
                    try await write(snapshot.document, basedOn: snapshot, root: root, tracksLocalEdit: true)
                    snapshot.indexNames()
                    return TaskWriteResult(task: try current(id: id, name: final, snapshot: snapshot), hadConflict: false,
                                           orderedItems: items(of: snapshot))
                }
                entry.parent = parent
            }
            snapshot.document.insert(entry, into: target, atTop: true)
            let ordered = order.compactMap { $0 == NewItemPlacement.gap ? TaskID(id) : snapshot.id(ofName: $0).map({ TaskID($0) }) }
            reorderLines(ordered, in: &snapshot.document)
            try await write(snapshot.document, basedOn: snapshot, root: root, tracksLocalEdit: true)
            snapshot.indexNames()
            return TaskWriteResult(task: try current(id: id, name: final, snapshot: snapshot), hadConflict: false,
                                   orderedItems: items(of: snapshot))
        }
    }

    /// Items refer to each other by ids, so the others keep following it (`dependents` need nothing).
    func rename(_ task: TaskItem, to newName: String, dependents: [TaskItem]) async throws -> TaskItem {
        guard nameProblem(in: newName) == nil else { throw TaskStoreError.invalidName(newName) }
        return try await writeWithRetry { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            if snapshot.isTaken(newName, except: id) { throw TaskStoreError.nameTaken(newName) }
            func rename(_ entries: inout [TaskEntry]) {
                for index in entries.indices {
                    if entries[index].id == id { entries[index].name = newName }
                    if entries[index].parent == id {
                        entries[index].parent = TaskLineIDs.open(newName)
                    }
                    rename(&entries[index].children)
                }
            }
            // A habit's days in Done keep the name they were done under: they go by the id.
            for section in snapshot.document.sections.indices where snapshot.document.sections[section].kind != .done {
                for group in snapshot.document.sections[section].groups.indices { rename(&snapshot.document.sections[section].groups[group].entries) }
            }
            if var file = snapshot.habits[id] {
                file.name = newName
                snapshot.habits[id] = file
            } else if place(of: id, in: snapshot.document) == nil {
                throw TaskStoreError.fileMissing(task.name)
            }
            try await write(snapshot.document, basedOn: snapshot, root: root, habit: snapshot.habits[id], tracksLocalEdit: true)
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

    func setText(_ text: String, of task: TaskItem, basedOn original: String?) async throws -> TaskWriteResult {
        try await writeWithRetry { root in
            var snapshot = try await read(root: root)
            let id = task.id.value
            let entry = snapshot.document.entry(id: id)
            guard let latest = snapshot.habits[id]?.note ?? entry?.note.joined(separator: "\n") else {
                throw TaskStoreError.fileMissing(task.name)
            }
            let habit = snapshot.habits[id]
            let stored = { (value: String) in habit == nil ? Self.lines(of: value).joined(separator: "\n") : value }
            let proposed = stored(text)
            let current = stored(latest)
            let baseline = original.map(stored)
            let merged: String
            if let baseline {
                guard let combined = MarkdownMerge.combine(base: baseline, current, proposed) else {
                    throw TaskStoreError.concurrentEdit(task.name)
                }
                merged = combined
            } else {
                merged = proposed
            }
            if var file = habit {
                file.note = merged
                try await write(file, basedOn: snapshot, root: root)
            } else {
                snapshot.document.update(id: id) { $0.note = Self.lines(of: merged) }
                try await write(snapshot.document, basedOn: snapshot, root: root, tracksLocalEdit: true)
            }
            return TaskWriteResult(task: task, hadConflict: baseline.map { $0 != current } ?? false,
                                   savedText: merged == proposed ? text : merged)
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
            collectLinkedChildren(of: &taken, from: &snapshot.document)
            taken = completedTaskTree(taken, snapshot: &snapshot)
            snapshot.document.insert(taken, into: .done, atTop: true)
            try await write(snapshot.document, basedOn: snapshot, root: root)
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
            filedItems(in: try await read(root: root))
        }
    }

    func filedItems(in snapshot: Snapshot) -> [TaskItem] {
        var rows: [TaskItem] = []
        var depths: [TaskID: Int] = [:]
        snapshot.document.walk { entry, section, parent, index in
            guard section == .done, !entry.writesID else { return }
            var task = item(entry, in: section, parent: parent, index: index, snapshot: snapshot)
            task.filedParentID = parent?.id.map({ TaskID($0) })
            let depth = task.filedParentID.map { depths[$0, default: 0] + 1 } ?? 0
            task.filedDepth = depth
            depths[task.id] = depth
            rows.append(task)
        }
        return rows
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
            func reopen(_ entry: inout TaskEntry) {
                entry.box = .open
                entry.completed = nil
                for index in entry.children.indices { reopen(&entry.children[index]) }
            }
            reopen(&taken)
            snapshot.document.insert(taken, into: .soon, atTop: true)
            try await write(snapshot.document, basedOn: snapshot, root: root, activeFirst: true)
            snapshot.indexNames()
            return try current(id: TaskLineIDs.open(taken.name), name: taken.name, snapshot: snapshot)
        }
    }
}
