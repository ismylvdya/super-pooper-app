import Foundation

/// A subtask goes with its parent: a line under a parent without a date of its own stands on the parent's day and in its
/// list, wherever the parent moves. A subtask with its own date, time or list is on its own.
extension TaskFileStore {
    /// The tasks standing under the line `id`, all the way down.
    func subtasks(under id: String, snapshot: Snapshot) -> [TaskItem] {
        var owners: Set<String> = [id]
        var found: [TaskItem] = []
        snapshot.document.walk { entry, section, parent, index in
            guard let owner = parent?.id, owners.contains(owner), let own = entry.id, snapshot.habits[own] == nil else { return }
            owners.insert(own)
            var task = item(entry, in: section, parent: parent, index: index, snapshot: snapshot)
            task.storeOrder = storeOrder(of: own, in: snapshot)
            found.append(task)
        }
        return found
    }

    /// Recover tagged children in the same section. Their own dates and times stay on their own lines.
    func gatherSubtasks(_ document: inout TaskDocument, habits: Set<String>) {
        var strays: [(id: String, parent: String)] = []
        document.walk { entry, section, parent, _ in
            guard parent == nil, section != .done, section != .trash,
                  let id = entry.id, !habits.contains(id), let owner = entry.parent, owner != id,
                  let home = place(of: owner, in: document), home.section == section else { return }
            strays.append((id, owner))
        }
        for stray in strays {
            guard var taken = document.remove(where: { $0.id == stray.id }) else { continue }
            taken.entry.parent = nil
            if !document.insert(taken.entry, under: stray.parent) {
                // Its parent stands under it (a loop of parents): it stays a line of its own.
                taken.entry.parent = stray.parent
                document.insert(taken.entry, into: taken.section)
            }
        }
    }
}

extension TaskFileStore {
    func recoverNames(in entry: inout TaskEntry, snapshot: inout Snapshot) {
        entry.name = UniqueName.free(entry.name) { snapshot.isTaken($0) }
        let id = TaskLineIDs.open(entry.name)
        entry.id = id
        entry.deleted = nil
        snapshot.names[id] = entry.name
        for index in entry.children.indices { recoverNames(in: &entry.children[index], snapshot: &snapshot) }
    }

    /// Collects both indented children and older children kept on their own line with a parent tag.
    func collectLinkedChildren(of entry: inout TaskEntry, from document: inout TaskDocument) {
        guard let id = entry.id else { return }
        var linked: [String] = []
        document.walk { child, section, parent, _ in
            if section != .done, section != .trash, parent == nil, child.parent == id, let childID = child.id {
                linked.append(childID)
            }
        }
        for childID in linked {
            guard var child = document.remove(where: { $0.id == childID })?.entry else { continue }
            child.parent = nil
            entry.children.append(child)
        }
        for index in entry.children.indices { collectLinkedChildren(of: &entry.children[index], from: &document) }
    }
}
