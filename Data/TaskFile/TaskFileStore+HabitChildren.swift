import Foundation

/// The subtasks of a habit or a repeatable task are tasks (D-178). They stand under the habit's one open line, which the
/// app writes anew (`mirror`, `carryMissedHabits`) and takes away (Done, a tick in Obsidian, delete): whenever a habit's line
/// goes, its subtasks stay, beside it in Next actions naming it (`🔼`), and come back under its next line.
extension TaskFileStore {
    /// Takes the open line of habit `id` out of the file: its subtasks stay in Next actions, naming the habit.
    @discardableResult
    func removeHabitLine(_ id: String, from document: inout TaskDocument) -> TaskEntry? {
        guard var taken = document.remove(where: { $0.id == id && $0.completed == nil })?.entry else { return nil }
        for var child in taken.children {
            child.parent = id
            document.insert(child, into: .soon)
        }
        taken.children = []
        return taken
    }

    func placeHabitLines(_ lines: [TaskEntry], in document: inout TaskDocument) {
        guard let next = document.sections.firstIndex(where: { $0.kind == .soon }) else { return }
        var pending = Dictionary(lines.compactMap { line in line.id.map { ($0, line) } }, uniquingKeysWith: { first, _ in first })

        func update(_ original: TaskEntry) -> TaskEntry {
            let replacement = original.id.flatMap { pending.removeValue(forKey: $0) }
            var line = replacement ?? original
            line.children = original.children.map(update)
            line.parent = original.parent
            if replacement != nil {
                line.inTodayPool = original.inTodayPool
                line.poolSection = original.poolSection
            }
            return line
        }

        for group in document.sections[next].groups.indices {
            let entries = document.sections[next].groups[group].entries
            document.sections[next].groups[group].entries = entries.map(update)
        }
        let additions = lines.filter { $0.id.map { pending[$0] != nil } == true }
        for var entry in additions.reversed() {
            let owner = entry.parent
            entry.parent = nil
            if owner.map({ document.insert(entry, under: $0) }) != true {
                entry.parent = owner
                document.sections[next].groups[0].entries.insert(entry, at: 0)
            }
        }
    }

    /// Where the line of `id` stands among a section's top-level lines.
    static func place(of id: String, in section: TaskDocument.Section) -> (group: Int, entry: Int)? {
        for group in section.groups.indices {
            if let entry = section.groups[group].entries.firstIndex(where: { $0.id == id }) { return (group, entry) }
        }
        return nil
    }

    /// The subtasks go under their habit's new line; those of a habit with no line stay beside, naming it.
    func give(_ children: [String: [TaskEntry]], to lines: inout [TaskEntry], document: inout TaskDocument) {
        var left = children
        for index in lines.indices {
            guard let id = lines[index].id, let own = left.removeValue(forKey: id) else { continue }
            lines[index].children += own
        }
        for (id, entries) in left.sorted(by: { $0.key < $1.key }) {
            for var entry in entries {
                entry.parent = id
                document.insert(entry, into: .soon)
            }
        }
    }

}
