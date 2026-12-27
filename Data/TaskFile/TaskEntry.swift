import Foundation

/// One line of the tasks file: `- [ ] Name 📅 2026-11-04 ⏰ 14:00 ⚠️ 🆔 a1b2c3`, the lines indented under it that are
/// not checkboxes (its text), and the checkboxes indented under it (its subtasks).
struct TaskEntry: Codable, Equatable, Sendable {
    enum Box: String, Codable, Sendable { case open, started, done, twice }

    var box: Box = .open
    var name: String
    var id: String?
    var date: LocalDate?
    var time: LocalTime?
    var zone: String?
    /// Rings as an alarm: the sound's id, or the format's word for the settings' sound.
    var alarm: String?
    var isHigh = false
    /// Its subtasks come up one at a time (`TaskItem.stepsOneByOne`).
    var stepsOneByOne = false
    /// Shown under Projects (`TaskItem.showsAsProject`).
    var showsAsProject = false
    var feel: TaskFeel = .neutral
    var routine: String?
    /// The parent's id, when the line does not stand under its parent (they are in different sections).
    var parent: String?
    /// The repeat rule in words (`RepeatTag`), only to be read: a habit's rule lives in its JSON file.
    var repeats: String?
    /// Its day passed and it was not done: it stands in the pool with a mark.
    var isOverdue = false
    /// In today's pool (`🏊 in_today_pool`).
    var inTodayPool = false
    /// Kept out of tomorrow's pool (`🏊 not_tomorrow_pool`): the day's turn leaves it out and takes the mark away.
    var notTomorrow = false
    /// The pool's section it stands in (`🏊 section_morning`): the word after `format.pool.sectionPrefix`.
    var poolSection: String?
    var completed: LocalDate?
    var quantity: HabitQuantityEntry?
    var deleted: LocalDate?
    var note: [String] = []
    var children: [TaskEntry] = []
    /// Its id is written in the line: a habit's and a repeatable task's are. A plain task goes by its line (`TaskLineIDs`).
    var writesID = true
}

extension TaskEntry {
    /// A checkbox is authoritative. Older quantity entries could also spell a partial or open day in the field.
    var habitResultBox: Box {
        guard box == .done, let quantity else { return box }
        switch quantity.mark {
        case .partial: return .started
        case nil: return .open
        case .done, .twice: return .done
        }
    }

    var isChecked: Bool { habitResultBox == .done || habitResultBox == .twice }

    func checkbox(format: TaskFileFormat) -> String {
        switch habitResultBox {
        case .open: return format.boxes.open
        case .started: return format.boxes.started
        case .done: return quantityAmount.map(String.init) ?? format.boxes.done
        case .twice: return format.boxes.twice
        }
    }

    mutating func readCheckbox(_ symbol: String, format: TaskFileFormat, legacy: Bool = false) {
        switch symbol {
        case format.boxes.started: box = .started
        case format.boxes.done: box = .done
        case format.boxes.twice: box = .twice
        case format.boxes.legacyTwice where legacy: box = .twice
        default:
            if let count = Int(symbol), count > 0, symbol.allSatisfy({ $0.isASCII && $0.isNumber }) {
                box = .done
                quantity = .amount(count)
            } else {
                box = .open
            }
        }
    }

    var quantityAmount: Int? {
        habitResultBox == .done ? quantity?.amount : nil
    }
}

extension TaskEntry {
    /// The line without its indent, or nil for any other line.
    init?(line: String, format: TaskFileFormat, alarmClockRings: Bool = true, legacyCheckbox: Bool = false) {
        guard let (symbol, content) = Self.checkboxParts(in: line) else { return nil }
        name = ""
        readCheckbox(symbol, format: format, legacy: legacyCheckbox)
        var tokens = content.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        // Fields stand at the end of the line: the first token from the end that is no field ends them, and a marker in
        // the middle of a name stays part of it.
        let markers = format.markers
        while let last = tokens.last {
            if format.legacyWords.contains(last) {} else if tokens.count >= 2, tokens[tokens.count - 2] == format.pool.marker, let word = format.poolWord(last) {
                take(word)
                tokens.removeLast()
            } else if let word = format.legacyPoolWord(last) {
                take(word)
            } else if last == markers.high || format.legacyHighMarkers.contains(last) { isHigh = true } else if last == markers.pleasant { feel = .pleasant } else if last == markers.energy { feel = .needEnergy } else if last == markers.overdue { isOverdue = true } else if last == markers.steps { stepsOneByOne = true } else if last == markers.project { showsAsProject = true } else if last == format.legacyStartedMarker { box = .started } else if tokens.count >= 2, read(last, marker: tokens[tokens.count - 2], format, alarmClockRings: alarmClockRings) {
                tokens.removeLast()
            } else if last.isEmpty {
                // A double space or a trailing one.
            } else {
                break
            }
            tokens.removeLast()
        }
        name = tokens.joined(separator: " ")
    }

    static func checkboxParts(in line: String) -> (String, Substring)? {
        guard line.hasPrefix("- ["), let end = line.firstIndex(of: "]") else { return nil }
        let start = line.index(after: end)
        guard start < line.endIndex, line[start] == " " else { return nil }
        return (String(line[line.index(line.startIndex, offsetBy: 3)..<end]), line[line.index(after: start)...])
    }

    /// What a pool word says (`TaskFileFormat.PoolWord`).
    private mutating func take(_ word: TaskFileFormat.PoolWord) {
        switch word {
        case .inPool: inTodayPool = true
        case .notTomorrow: notTomorrow = true
        case .section(let section): poolSection = poolSection ?? section
        }
    }

    /// Takes `value` as the field of `marker`; false when it is no such pair.
    private mutating func read(_ value: String, marker: String, _ format: TaskFileFormat, alarmClockRings: Bool) -> Bool {
        let markers = format.markers
        switch marker {
        case markers.id: id = value
        case markers.date:
            guard let day = LocalDate(isoString: value) else { return false }
            date = day
        case markers.time:
            guard let clock = LocalTime(string: value) else { return false }
            time = clock
        case markers.alarm:
            guard let clock = LocalTime(string: value) else { return false }
            time = clock
            if alarmClockRings, alarm == nil { alarm = format.alarmDefaultSound }
        case markers.ringtone, format.legacyAlarmMarker: alarm = value
        case markers.zone: zone = value
        case format.legacyEstimateMarker:
            return Int(value) != nil
        case markers.quantity:
            guard let entry = HabitQuantityEntry(field: value) else { return false }
            quantity = entry
        case markers.routine: routine = value
        case markers.parent: parent = value
        case markers.repeats: repeats = value
        case markers.completed:
            guard let day = LocalDate(isoString: value) else { return false }
            completed = day
        case markers.deleted:
            guard let day = LocalDate(isoString: value) else { return false }
            deleted = day
        default: return format.legacyMarkers.contains(marker)
        }
        return true
    }

    /// The line without its indent.
    func line(format: TaskFileFormat, writesPoolTags: Bool = true, writesCompletion: Bool = true) -> String {
        let markers = format.markers
        var parts = ["- [\(checkbox(format: format))]", name]
        func add(_ marker: String, _ value: String?) { if let value { parts += [marker, value] } }
        add(markers.date, date?.isoString)
        // A time that rings says so in its own marker; a sound of its own stands apart, as a rare thing.
        add(alarm == nil ? markers.time : markers.alarm, time?.string)
        add(markers.zone, zone)
        if time != nil, alarm != format.alarmDefaultSound { add(markers.ringtone, alarm) }
        if isHigh { parts.append(markers.high) }
        switch feel {
        case .pleasant: parts.append(markers.pleasant)
        case .needEnergy: parts.append(markers.energy)
        case .neutral: break
        }
        add(markers.routine, routine)
        add(markers.parent, parent.map(TaskLineIDs.written))
        if stepsOneByOne { parts.append(markers.steps) }
        if showsAsProject { parts.append(markers.project) }
        add(markers.repeats, repeats)
        if isOverdue { parts.append(markers.overdue) }
        if writesPoolTags, inTodayPool { add(format.pool.marker, format.pool.tag) }
        if notTomorrow { add(format.pool.marker, format.pool.notTomorrowTag) }
        if writesPoolTags, let poolSection { add(format.pool.marker, format.pool.sectionPrefix + poolSection) }
        if writesCompletion { add(markers.completed, completed?.isoString) }
        add(markers.deleted, deleted?.isoString)
        if writesID { add(markers.id, id) }
        return parts.joined(separator: " ")
    }
}
