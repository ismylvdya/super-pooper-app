import Foundation

/// Subtasks in the pool: each right under its parent (after the parent's earlier subtasks), one level deeper,
/// whatever the sort does to the other tasks; siblings in the order set on the parent's page, the others after
/// them in pool order. A subtask whose parent is not in the list stays where it was, with the parent's name over its own
/// (`DayItem.project`), so it is clear what it belongs to.
enum SubtaskNesting {
    static func nested(_ items: [DayItem]) -> [DayItem] {
        let byName = Dictionary(items.map { ($0.id.noteName, $0.id) }, uniquingKeysWith: { first, _ in first })
        var children: [String: [DayItem]] = [:]
        var roots: [DayItem] = []
        for item in items {
            let parent = item.task.projects.lazy.compactMap { byName[$0.noteName] }.first { $0 != item.id }
            if let parent {
                children[parent, default: []].append(item)
            } else {
                var alone = item
                if alone.project == nil { alone.project = item.task.projects.first { !$0.isSameNoteName(as: item.id) } }
                roots.append(alone)
            }
        }
        var result: [DayItem] = []
        var placed: Set<String> = []
        func place(_ item: DayItem, depth: Int) {
            guard placed.insert(item.id).inserted else { return }
            var nested = item
            nested.depth = depth
            nested.hasSubtasks = !(children[item.id] ?? []).isEmpty
            result.append(nested)
            let siblings = SubtaskOrder.stable(children[item.id] ?? [], order: \.task.subtaskOrder)
            for child in TaskLineOrder.sorted(siblings, by: \.task) { place(child, depth: depth + 1) }
        }
        for root in roots { place(root, depth: 0) }
        // Subtasks of each other (a loop of parents) have no root: they keep their places at the end.
        for item in items where !placed.contains(item.id) { place(item, depth: 0) }
        return result
    }
}
