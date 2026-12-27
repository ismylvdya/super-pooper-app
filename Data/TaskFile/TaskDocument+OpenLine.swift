import Foundation

extension TaskDocument {
    /// Where a note stands in the file, counted from 0, and its name.
    struct OpenLine: Equatable, Sendable {
        let number: Int
        let name: String
    }

    /// The item's line: a habit's open one, not its days in Done, which have its id too; with no open one, nothing: its days stand in Done's file.
    func openLine(of id: String, format: TaskFileFormat, in writtenText: String) -> OpenLine? {
        func find(_ entries: [TaskEntry], where isIt: (TaskEntry) -> Bool) -> TaskEntry? {
            for entry in entries {
                if entry.id == id, isIt(entry) { return entry }
                if let child = find(entry.children, where: isIt) { return child }
            }
            return nil
        }
        func found(where isIt: (TaskSection, TaskEntry) -> Bool) -> TaskEntry? {
            for section in sections {
                guard let kind = section.kind else { continue }
                for group in section.groups {
                    if let entry = find(group.entries, where: { isIt(kind, $0) }) { return entry }
                }
            }
            return nil
        }
        guard let entry = found(where: { kind, entry in kind != .trash && !(kind == .done && entry.writesID) }) ?? found(where: { _, _ in true }) else { return nil }
        let wanted = entry.line(format: format, writesPoolTags: false, writesCompletion: false)
        let lines = writtenText.components(separatedBy: "\n")
        if let date = entry.completed, !entry.writesID {
            let title = "### " + date.isoString
            if let start = lines.firstIndex(of: title) {
                let group = lines.indices.dropFirst(start + 1).prefix { !lines[$0].hasPrefix("##") }
                let matching = group.filter { index in
                    TaskEntry(line: lines[index].trimmingCharacters(in: .whitespaces), format: format)?.name == entry.name
                }
                if let index = TaskLineIDs.filedOccurrence(id, name: entry.name, day: date).flatMap({ matching.reversed().dropFirst($0).first }) {
                    return OpenLine(number: index, name: entry.name)
                }
            }
        }
        let exact = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == wanted }
        let index = exact ?? lines.firstIndex { line in
            let parsed = TaskEntry(line: line.trimmingCharacters(in: .whitespaces), format: format)
            return parsed?.name == entry.name && (!entry.writesID || parsed?.id == id)
        }
        return index.map { OpenLine(number: $0, name: entry.name) }
    }
}
