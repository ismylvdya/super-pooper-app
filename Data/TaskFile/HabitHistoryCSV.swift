import Foundation

/// The history rows use the same checkbox vocabulary as the live Markdown line.
enum HabitHistoryCSV {
    private static let header = "date,done"
    private static let legacyHeader = "date,checkbox,quantity"

    static func isCurrent(_ text: String) -> Bool { text.hasPrefix("\n" + header + "\n") }

    static func decode(_ text: String, id: String, name: String, format: TaskFileFormat) -> [TaskEntry]? {
        let rows = text.split(whereSeparator: \.isNewline)
        guard let first = rows.first, first == header || first == legacyHeader else { return nil }
        let legacy = first == legacyHeader
        var entries: [TaskEntry] = []
        for row in rows.dropFirst() {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == (legacy ? 3 : 2), let date = LocalDate(isoString: String(fields[0])) else { return nil }
            var entry = TaskEntry(name: name)
            entry.id = id
            entry.completed = date
            let symbol = legacy && !fields[2].isEmpty ? fields[2] : fields[1]
            entry.readCheckbox(String(symbol), format: format, legacy: legacy && fields[2].isEmpty)
            entries.append(entry)
        }
        return entries
    }

    static func encode(_ entries: [TaskEntry], format: TaskFileFormat) -> String {
        let rows = Dictionary(grouping: entries.compactMap { entry in entry.completed.map { ($0, entry) } }, by: { $0.0 })
        let lines = rows.keys.sorted(by: >).map { day in
            let entries = rows[day, default: []].map(\.1)
            let symbol = entries.first(where: { $0.quantityAmount != nil })?.checkbox(format: format)
                ?? (entries.filter(\.isChecked).count > 1 ? format.boxes.twice
                    : entries.first(where: \.isChecked)?.checkbox(format: format))
                ?? entries.first(where: { $0.box == .started })?.checkbox(format: format)
                ?? "0"
            return "\(day.isoString),\(symbol)"
        }
        return (["", header] + lines + [""]).joined(separator: "\n")
    }

}

extension TaskFileStore {
    func historyURL(for id: String, root: URL) -> URL {
        habitsFolder(root: root).appendingPathComponent(id + format.habitHistorySuffix)
    }

    func readHistory(_ url: URL, id: String, name: String) throws -> (String, [TaskEntry])? {
        guard fileSystem.fileExists(url) else {
            historyCache[url] = nil
            return nil
        }
        if let cached = historyCache[url], fileSystem.modificationDate(of: url) == cached.modified {
            return (cached.text, cached.entries.map { original in
                var entry = original
                entry.name = name
                return entry
            })
        }
        let file = try fileSystem.read(url)
        guard let entries = HabitHistoryCSV.decode(file.text, id: id, name: name, format: format) else {
            throw TaskStoreError.brokenFrontmatter(url.lastPathComponent)
        }
        if let modified = file.modificationDate { historyCache[url] = (modified, file.text, entries) }
        return (file.text, entries)
    }

    func historyChanges(_ document: TaskDocument, basedOn snapshot: Snapshot, root: URL) -> [FileChange] {
        let entries = document.historyRows(ids: snapshot.historyIDs)
        let previous = snapshot.original.historyRows(ids: snapshot.historyIDs)
        return snapshot.historyIDs.sorted().compactMap { id in
            let url = historyURL(for: id, root: root)
            let base = snapshot.source[url]
            let rows = entries[id] ?? []
            guard base != nil || !rows.isEmpty else { return nil }
            if let base, HabitHistoryCSV.isCurrent(base), rows == previous[id, default: []] { return nil }
            let text = HabitHistoryCSV.encode(rows, format: format)
            guard base != text else { return nil }
            return FileChange(url: url, base: base, text: text, mergeMarkdown: false)
        }
    }

    /// Live results use the open line until its logical day is over.
    func recordHabit(_ mark: HabitMark?, quantity: HabitQuantityEntry? = nil, tracksQuantity: Bool = false,
                     day: LocalDate, file: HabitFile, snapshot: inout Snapshot) {
        if day != today() {
            if tracksQuantity { snapshot.document.setQuantity(quantity, on: day, habit: file.id, name: file.name) }
            else { snapshot.document.setMark(mark, on: day, habit: file.id, name: file.name) }
            return
        }

        setDayMarkerIfMissing(in: &snapshot.document)
        let effective = tracksQuantity ? quantity?.mark : mark
        let box: TaskEntry.Box = switch effective {
        case .done: .done
        case .partial: .started
        case .twice: .twice
        case nil: .open
        }
        snapshot.document.removeHistory(on: day, habit: file.id)
        func update(_ line: inout TaskEntry) {
            line.box = box
            line.quantity = tracksQuantity ? quantity : nil
            if logicalDay(of: line) != day {
                line.date = day
                line.time = nil
                line.zone = nil
                line.alarm = nil
            }
        }
        if let location = place(of: file.id, in: snapshot.document), location.section != .done,
           snapshot.document.update(id: file.id, in: location.section, update) { return }
        var line = habitLine(file, item: habit(of: file, snapshot: snapshot), date: day, time: file.reminderTimes.first)
        update(&line)
        snapshot.document.insert(line, into: .soon, atTop: true)
    }
}

extension TaskDocument {
    func historyRows(ids: Set<String>) -> [String: [TaskEntry]] {
        var result: [String: [TaskEntry]] = [:]
        walk { entry, section, _, _ in
            if section == .done, let id = entry.id, ids.contains(id), entry.completed != nil {
                result[id, default: []].append(entry)
            }
        }
        return result
    }

    mutating func removeHistory(on day: LocalDate, habit id: String) {
        while remove(in: .done, where: { $0.id == id && $0.completed == day }) != nil {}
    }

    func withoutHistory(ids: Set<String>) -> TaskDocument {
        var result = self
        func keeping(_ entries: [TaskEntry]) -> [TaskEntry] {
            entries.compactMap { original in
                guard original.id.map(ids.contains) != true || original.completed == nil else { return nil }
                var entry = original
                entry.children = keeping(entry.children)
                return entry
            }
        }
        for section in result.sections.indices where result.sections[section].kind == .done {
            for group in result.sections[section].groups.indices {
                result.sections[section].groups[group].entries = keeping(result.sections[section].groups[group].entries)
            }
        }
        return result
    }
}
