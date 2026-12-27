import Foundation

/// The history rows use the same checkbox vocabulary as the live Markdown line.
enum HabitHistoryCSV {
    private static let header = "date,checkbox,quantity"

    static func decode(_ text: String, id: String, name: String, format: TaskFileFormat) -> [TaskEntry]? {
        let rows = text.split(whereSeparator: \.isNewline)
        guard let first = rows.first, first == header else { return nil }
        return rows.dropFirst().reduce(into: Optional<[TaskEntry]>([])) { entries, row in
            guard entries != nil else { return }
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 3, let date = LocalDate(isoString: String(fields[0])),
                  let mark = TaskEntry(line: "- [\(fields[1])] mark", format: format) else {
                entries = nil
                return
            }
            var entry = TaskEntry(box: mark.box, name: name)
            entry.id = id
            entry.completed = date
            if !fields[2].isEmpty {
                guard let amount = Int(fields[2]), amount > 0, entry.box == .done else {
                    entries = nil
                    return
                }
                entry.quantity = .amount(amount)
            }
            entries?.append(entry)
        }
    }

    static func encode(_ entries: [TaskEntry], format: TaskFileFormat) -> String {
        let rows = entries.sorted { ($0.completed?.isoString ?? "") > ($1.completed?.isoString ?? "") }.compactMap { entry -> String? in
            guard let day = entry.completed else { return nil }
            let box: String
            switch entry.habitResultBox {
            case .open: box = format.boxes.open
            case .started: box = format.boxes.started
            case .done: box = format.boxes.done
            case .twice: box = format.boxes.twice
            }
            return [day.isoString, box, entry.quantityAmount.map(String.init) ?? ""].joined(separator: ",")
        }
        return (["", header] + rows + [""]).joined(separator: "\n")
    }
}

extension TaskFileStore {
    func historyURL(for id: String, root: URL) -> URL {
        habitsFolder(root: root).appendingPathComponent(id + format.habitHistorySuffix)
    }

    func historyChanges(_ document: TaskDocument, basedOn snapshot: Snapshot, root: URL) -> [FileChange] {
        let entries = document.historyRows(ids: snapshot.historyIDs)
        return snapshot.historyIDs.sorted().compactMap { id in
            let url = historyURL(for: id, root: root)
            let base = snapshot.source[url]
            let rows = entries[id] ?? []
            guard base != nil || !rows.isEmpty else { return nil }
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
        while result.remove(in: .done, where: { $0.id.map(ids.contains) == true && $0.completed != nil }) != nil {}
        return result
    }
}
