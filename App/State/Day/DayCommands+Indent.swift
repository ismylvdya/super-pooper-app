import Foundation

/// Changes a task’s nesting by one level (`SubtaskIndent`).
extension DayCommands {
    /// One tab right, under the row above it in `rows` (the list as shown).
    func indent(_ name: String, rows: [DayItem]) async {
        guard let task = tasks.task(named: name), let edits = SubtaskIndent.indent(name, rows: rows, tasks: tasks.tasks) else { return }
        await writer.write(task, edits)
    }

    /// One level up; out of its parent altogether, its line goes right after the parent's.
    func outdent(_ name: String) async {
        guard let task = tasks.task(named: name), let out = SubtaskIndent.outdent(name, tasks: tasks.tasks) else { return }
        let lines = tasks.tasks.filter { $0.storeOrder != nil && ($0.status == task.status || $0.name.isSameNoteName(as: out.parent)) }
        let order = out.edits.first == .parent(nil) ? SubtaskIndent.order(placing: name, after: out.parent, among: lines) : []
        await writer.write(task, out.edits, order: order)
    }

    /// Carried out of its family to the top level: no parent, its line where it was let go in `order` (the list's rows).
    func unnest(_ name: String, order: [String], section: String?, on date: LocalDate?) async {
        guard let task = tasks.task(named: name), !task.projects.isEmpty else { return }
        if let date, !task.isHabit {
            await relocateTask(name, to: .pool(day: date, section: section, order: order), fromScheduled: false,
                               slot: nil, additionalEdits: [.parent(nil), .subtaskOrder(nil)])
        } else {
            await writer.write(task, [.parent(nil), .subtaskOrder(nil)], order: order)
        }
    }
}
