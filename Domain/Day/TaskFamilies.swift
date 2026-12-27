import Foundation

/// A family shares its ordinary root's placement. Projects and sequential workflows own their own child presentation.
struct TaskFamilies {
    private let byName: [NoteName: TaskItem]

    init(_ tasks: [TaskItem]) {
        byName = Dictionary(tasks.map { ($0.name.noteName, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func ancestors(of task: TaskItem) -> [TaskItem] {
        guard !task.isHabit else { return [] }
        var seen: Set<TaskID> = [task.id]
        var parents: [TaskItem] = []
        var current = task
        while let name = current.projects.first,
              let parent = byName[name.noteName],
              seen.insert(parent.id).inserted {
            parents.append(parent)
            current = parent
        }
        return parents
    }

    func placementOwner(of task: TaskItem) -> TaskItem? {
        guard task.storeOrder == nil || task.subtaskOrder != nil else { return nil }
        return ancestors(of: task).prefix {
            !$0.showsAsProject && ($0.isHabit || !$0.stepsOneByOne || $0.status.isCompleted)
        }.last
    }

    func isBlocked(_ task: TaskItem, on date: LocalDate? = nil, skipped: Set<String> = []) -> Bool {
        ancestors(of: task).contains { parent in
            parent.status.isCompleted || parent.isArchived || skipped.containsNoteName(parent.name)
                || (date.map { parent.isHabit && parent.isDone(on: $0) } ?? false)
        }
    }
}
