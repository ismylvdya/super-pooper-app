import Foundation

extension TaskFileStore: FiledTaskOrdering {
    func arrangeFiled(_ days: [FiledDayOrder], nesting: FiledNesting?) async throws -> [TaskItem] {
        try await writeWithRetry { root in
            var snapshot = try await read(root: root)
            guard let index = snapshot.document.sections.firstIndex(where: { $0.kind == .done }) else { return [] }
            let original = snapshot.document.sections[index].groups.flatMap(\.entries)
            var entries: [TaskID: TaskEntry] = [:]
            var parents: [TaskID: TaskID] = [:]
            var sequence: [TaskID] = []
            func indexRows(_ rows: [TaskEntry], parent: TaskID?) {
                for var row in rows {
                    guard let id = row.id.map({ TaskID($0) }), !row.writesID else { continue }
                    indexRows(row.children, parent: id)
                    row.children = []
                    entries[id] = row
                    parents[id] = parent
                    sequence.append(id)
                }
            }
            indexRows(original, parent: nil)
            if let nesting {
                guard entries[nesting.entry] != nil else { throw TaskStoreError.fileMissing(nesting.entry.value) }
                var ancestor = nesting.parent
                while let current = ancestor {
                    guard current != nesting.entry else { throw TaskStoreError.concurrentEdit(nesting.entry.value) }
                    ancestor = parents[current]
                }
                if let parent = nesting.parent, entries[parent] == nil { throw TaskStoreError.fileMissing(parent.value) }
                parents[nesting.entry] = nesting.parent
                entries[nesting.entry]?.parent = nil
            }

            var ranked: [TaskID] = []
            var seen: Set<TaskID> = []
            for day in days {
                for id in day.entries where seen.insert(id).inserted {
                    guard entries[id] != nil else { throw TaskStoreError.concurrentEdit(format.doneFile) }
                    entries[id]?.completed = day.day
                    ranked.append(id)
                }
            }
            ranked += sequence.filter { !seen.contains($0) }
            var children: [TaskID: [TaskID]] = [:]
            for id in ranked {
                if let parent = parents[id] { children[parent, default: []].append(id) }
            }
            if let nesting, let parent = nesting.parent {
                var siblings = children[parent, default: []].filter { $0 != nesting.entry }
                siblings.insert(nesting.entry, at: min(max(nesting.index, 0), siblings.count))
                children[parent] = siblings
            }

            func branch(_ id: TaskID, day: LocalDate?) -> TaskEntry? {
                guard var entry = entries[id] else { return nil }
                entry.completed = day
                entry.children = children[id, default: []].compactMap { branch($0, day: day) }
                return entry
            }
            let roots = ranked.filter { parents[$0] == nil }.compactMap { branch($0, day: entries[$0]?.completed) }
            let history = original.filter(\.writesID)
            snapshot.document.sections[index].groups = [TaskDocument.Group(title: nil, entries: roots + history)]
            try await write(snapshot.document, basedOn: snapshot, root: root)
            TaskLineIDs.assign(to: &snapshot.document, habits: snapshot.historyIDs, habitNames: snapshot.habits.mapValues(\.name))
            return filedItems(in: snapshot)
        }
    }
}
