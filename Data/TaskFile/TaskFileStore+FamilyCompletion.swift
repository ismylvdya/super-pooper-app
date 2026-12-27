import Foundation

extension TaskFileStore {
    /// A finished ordinary branch is filed as one tree. Repeating descendants keep their open lines.
    func completedTaskTree(_ original: TaskEntry, snapshot: inout Snapshot, forFiling: Bool = true) -> TaskEntry {
        var entry = original
        if !entry.isChecked { entry.box = .done }
        entry.completed = forFiling ? today() : nil
        if forFiling {
            entry.inTodayPool = false
            entry.poolSection = nil
        }
        entry.isOverdue = false
        entry.children = []
        for child in original.children {
            if let id = child.id, snapshot.habits[id] != nil {
                var habit = completedHabitTree(child, snapshot: &snapshot)
                habit.parent = nil
                snapshot.document.insert(habit, into: .soon, atTop: true)
            } else {
                var completed = completedTaskTree(child, snapshot: &snapshot, forFiling: forFiling)
                completed.parent = nil
                entry.children.append(completed)
            }
        }
        return entry
    }

    func completeCheckedSubtree(of id: String, in snapshot: inout Snapshot) {
        guard let location = place(of: id, in: snapshot.document), location.section != .done,
              location.entry.isChecked, snapshot.habits[id] == nil else { return }
        var family = location.entry
        collectLinkedChildren(of: &family, from: &snapshot.document)
        guard !family.children.isEmpty else { return }
        let completed = completedTaskTree(family, snapshot: &snapshot, forFiling: false)
        snapshot.document.update(id: id, in: location.section) { $0 = completed }
    }

    /// Repeating parents keep their structure of repeating descendants; their ordinary task branches go to Done.
    func completedHabitTree(_ original: TaskEntry, snapshot: inout Snapshot) -> TaskEntry {
        guard let id = original.id, let file = snapshot.habits[id] else { return original }
        let day = today()
        let habit = habit(of: file, snapshot: snapshot)
        var entry = original
        if logicalDay(of: entry) != day {
            entry.date = day
            entry.time = nil
            entry.zone = nil
            entry.alarm = nil
        }
        if file.options.quantityTracking != nil {
            entry.box = .done
            entry.quantity = original.quantityAmount.map(HabitQuantityEntry.amount)
                ?? habit.quantityEntry(on: day)?.amount.map(HabitQuantityEntry.amount)
                ?? .amount(HabitQuantity.minimum)
        } else {
            entry.box = habit.isTwiceADay ? .twice : .done
        }
        entry.children = []
        for child in original.children {
            if let childID = child.id, snapshot.habits[childID] != nil {
                var completed = completedHabitTree(child, snapshot: &snapshot)
                completed.parent = nil
                entry.children.append(completed)
            } else {
                var completed = completedTaskTree(child, snapshot: &snapshot)
                completed.parent = id
                snapshot.document.insert(completed, into: .done, atTop: true)
            }
        }
        return entry
    }

    func completeHabitDescendants(of id: String, snapshot: inout Snapshot) {
        guard var family = snapshot.document.openLine(of: id), let location = place(of: id, in: snapshot.document) else { return }
        collectLinkedChildren(of: &family, from: &snapshot.document)
        var completed = completedHabitTree(family, snapshot: &snapshot)
        completed.box = family.box
        completed.quantity = family.quantity
        snapshot.document.update(id: id, in: location.section) { $0 = completed }
    }
}
