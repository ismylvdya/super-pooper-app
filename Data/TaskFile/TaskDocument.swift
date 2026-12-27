import Foundation

/// The tasks file: second-level headings are the sections (the planning levels), lines with a checkbox the tasks. A
/// third-level heading is a group of an older file (its own list, or a section of its Today), made anew once. Whatever else the file holds — a section of the user's own, a line that is no
/// task — stays where it is, word for word.
struct TaskDocument: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        var title: String?
        var entries: [TaskEntry] = []
    }

    struct Section: Equatable, Sendable {
        var kind: TaskSection?
        var title: String
        var poolHeadings: [String] = []
        var groups: [Group] = [Group(title: nil)]
        /// The lines that are not tasks, and all the lines of a section of the user's own.
        var other: [String] = []
    }

    private static let sectionPrefix = "## "
    private static let groupPrefix = "### "
    private static let poolSectionPrefix = "#### "
    private static let indexStart = "%% SuperPooper index %%"
    private static let manualIndexStart = "%% SuperPooper index: manual %%"
    private static let indexEnd = "%% End SuperPooper index %%"

    var prelude: [String] = []
    var sections: [Section] = []
    /// It was read from an older file with a section of today (`legacyTodaySections`), whose lines now stand in Next actions.
    var hadTodaySection = false
    var hasInvalidCheckbox = false

    /// A new file: every section, empty.
    init(format: TaskFileFormat) {
        sections = TaskSection.allCases.map { Section(kind: $0, title: format.title(of: $0)) }
    }

    init(text: String, format: TaskFileFormat) {
        var lines = Self.withoutIndex(text.components(separatedBy: "\n"))
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            prelude = Array(lines[...end])
            lines.removeFirst(end + 1)
        }
        var kinds = Dictionary(TaskSection.allCases.map { (format.title(of: $0), $0) }, uniquingKeysWith: { first, _ in first })
            .merging(format.legacySections) { current, _ in current }
            .merging(format.legacyTodaySections.map { ($0, TaskSection.soon) }) { current, _ in current }
        // A file with no Next actions is an older one, where its title today meant what Next actions is.
        if !lines.contains(Self.sectionPrefix + format.sections.soon) {
            kinds[format.sections.halfYear] = .soon
        }
        // Where lines go: the deepest entries open now, by their indents.
        var path: [(indent: Int, keys: [Int])] = []
        let alarmClockRings = lines.contains(format.formatMarker)
        let legacyBoxes = alarmClockRings && !lines.contains(format.checkboxFormatMarker)
        var inPool = false
        var poolSection = format.pool.restSection
        for line in lines where line != format.formatMarker && line != format.checkboxFormatMarker {
            if line.hasPrefix(Self.sectionPrefix) {
                let title = String(line.dropFirst(Self.sectionPrefix.count)).trimmingCharacters(in: .whitespaces)
                sections.append(Section(kind: kinds[title], title: title))
                inPool = false
                poolSection = format.pool.restSection
                path = []
                continue
            }
            guard let last = sections.indices.last else {
                prelude.append(line)
                continue
            }
            guard sections[last].kind != nil else {
                sections[last].other.append(line)
                continue
            }
            let isNextActions = sections[last].kind == .soon && sections[last].title == format.sections.soon
            if isNextActions, inPool, line.hasPrefix(Self.poolSectionPrefix) {
                let title = String(line.dropFirst(Self.poolSectionPrefix.count)).trimmingCharacters(in: .whitespaces)
                poolSection = PoolSectionTag.tag(ofTitle: title)
                sections[last].poolHeadings.append(title)
                path = []
                continue
            }
            if line.hasPrefix(Self.groupPrefix) {
                let title = String(line.dropFirst(Self.groupPrefix.count)).trimmingCharacters(in: .whitespaces)
                if isNextActions && ([format.pool.heading, format.pool.outsideHeading, format.pool.legacyOutsideHeading].contains(title)) {
                    inPool = title == format.pool.heading
                    poolSection = format.pool.restSection
                } else {
                    inPool = false
                    sections[last].groups.append(Group(title: title))
                }
                path = []
                continue
            }
            let indent = Self.indent(of: line, format: format)
            let content = String(line.drop(while: \.isWhitespace))
            if var entry = TaskEntry(line: content, format: format, alarmClockRings: alarmClockRings, legacyCheckbox: legacyBoxes) {
                if let (symbol, _) = TaskEntry.checkboxParts(in: content), symbol != entry.checkbox(format: format) {
                    hasInvalidCheckbox = true
                }
                while let top = path.last, top.indent >= indent { path.removeLast() }
                let group = sections[last].groups.count - 1
                if inPool {
                    entry.inTodayPool = true
                    entry.poolSection = poolSection
                }
                if sections[last].kind == .done,
                   let date = sections[last].groups[group].title.flatMap(LocalDate.init(isoString:)) {
                    entry.completed = date
                }
                Self.append(entry, under: path.last?.keys ?? [], in: &sections[last].groups[group].entries)
                let siblings = Self.entries(at: path.last?.keys ?? [], in: sections[last].groups[group].entries)
                path.append((indent, (path.last?.keys ?? []) + [siblings.count - 1]))
            } else if content.isEmpty {
                if let owner = path.last {
                    let group = sections[last].groups.count - 1
                    Self.update(owner.keys, in: &sections[last].groups[group].entries) { $0.note.append("") }
                }
            } else if let owner = path.last(where: { $0.indent < indent }) {
                let group = sections[last].groups.count - 1
                let depth = format.indent.count
                let text = String(line.dropFirst(min(owner.indent + depth, line.prefix { $0.isWhitespace }.count)))
                Self.update(owner.keys, in: &sections[last].groups[group].entries) { $0.note.append(text) }
            } else {
                sections[last].other.append(line)
            }
        }
        for index in sections.indices {
            sections[index].groups = sections[index].groups.map { group in
                var group = group
                group.entries = group.entries.map(Self.trimmingNotes)
                return group
            }
            if legacyBoxes, sections[index].kind == .soon {
                let standard = format.pool.sectionOrder.map(PoolSectionTag.title(ofTag:))
                let tags = Set(format.pool.sectionOrder)
                var headings = sections[index].poolHeadings
                var ordered = standard.makeIterator()
                if headings.filter({ tags.contains(PoolSectionTag.tag(ofTitle: $0)) }).count == standard.count {
                    headings = headings.map { tags.contains(PoolSectionTag.tag(ofTitle: $0)) ? ordered.next() ?? $0 : $0 }
                    sections[index].poolHeadings = headings
                }
            }
            while sections[index].other.last?.isEmpty == true { sections[index].other.removeLast() }
            while sections[index].other.first?.isEmpty == true { sections[index].other.removeFirst() }
        }
        while prelude.last?.isEmpty == true { prelude.removeLast() }
        while prelude.first?.isEmpty == true { prelude.removeFirst() }
        hadTodaySection = takeTodaySections(format: format)
        mergeLegacySections(format: format)
        // A section the file has not got yet goes after the one before it in a new file's order;
        // Done, which has a file of its own, at the end.
        for section in TaskSection.allCases where !sections.contains(where: { $0.kind == section }) {
            let before = TaskSection.allCases.prefix { $0 != section }
            let after = section == .done ? nil : sections.lastIndex { $0.kind.map(before.contains) ?? false }
            let spot = after.map { $0 + 1 } ?? sections.count
            sections.insert(Section(kind: section, title: format.title(of: section)), at: spot)
        }
    }

    /// A section under an older title goes by its title now. Several for one list join in the first that does not have
    /// an older title, which stays where it stands.
    private mutating func mergeLegacySections(format: TaskFileFormat) {
        var merged: [Section] = []
        for section in sections {
            guard let kind = section.kind else {
                merged.append(section)
                continue
            }
            let same = sections.filter { $0.kind == kind }
            let isOlder = { (title: String) in format.legacySections[title] != nil || format.legacyTodaySections.contains(title) }
            let host = same.first { !isOlder($0.title) } ?? same[0]
            guard section.title == host.title else { continue }
            var joined = section
            joined.title = format.title(of: kind)
            // An older section's lines join the first group; its headings stay groups of their own (an older file's own
            // lists, which become projects).
            for older in same where older.title != host.title {
                joined.groups[0].entries += older.groups.filter { $0.title == nil }.flatMap(\.entries)
                joined.groups += older.groups.filter { $0.title != nil }
                joined.other += older.other
            }
            merged.append(joined)
        }
        sections = merged
    }

    func tasksText(format: TaskFileFormat) -> String {
        let body = text(of: sections.filter { $0.kind.map { !TaskSection.separateFiles.contains($0) } ?? true }, prelude: prelude, format: format)
        return body + "\n" + Self.index(format: format) + "\n"
    }

    func recordedDay(format: TaskFileFormat) -> LocalDate? {
        prelude.lazy.compactMap { line -> LocalDate? in
            guard line.hasPrefix(format.dayMarkerPrefix), line.hasSuffix(format.dayMarkerSuffix) else { return nil }
            return LocalDate(isoString: String(line.dropFirst(format.dayMarkerPrefix.count).dropLast(format.dayMarkerSuffix.count)))
        }.first
    }

    static func hasCurrentIndex(_ text: String, format: TaskFileFormat) -> Bool {
        let lines = text.components(separatedBy: "\n")
        return text.hasSuffix(index(format: format) + "\n")
            && (text.hasPrefix("\n") || text.hasPrefix("---\n"))
            && lines.contains(groupPrefix + format.pool.heading)
            && lines.filter { $0 == indexStart || $0 == manualIndexStart }.count == 1
            && lines.contains(format.formatMarker) && lines.contains(format.checkboxFormatMarker)
            && lines.contains(groupPrefix + format.pool.outsideHeading)
    }

    private static func index(format: TaskFileFormat) -> String {
        let links = [format.doneFile].map { file in
            "## [[\((file as NSString).deletingPathExtension)]]  "
        }
        return ([indexStart] + links + [indexEnd]).joined(separator: "\n")
    }

    private static func withoutIndex(_ lines: [String]) -> [String] {
        var ranges: [ClosedRange<Int>] = []
        var start: Int?
        for (index, line) in lines.enumerated() {
            if line == indexStart || line == manualIndexStart {
                start = index
            } else if line == indexEnd, let first = start {
                ranges.append(first...index)
                start = nil
            }
        }
        var remaining = lines
        for range in ranges.reversed() { remaining.removeSubrange(range) }
        return remaining
    }

    func archiveText(in kind: TaskSection, format: TaskFileFormat, preserving original: String? = nil) -> String {
        let owned = sections.filter { $0.kind == kind }
        guard let original else { return text(of: owned, prelude: [], format: format) }
        let existing = TaskDocument(text: original, format: format)
        var kept = existing.sections.filter { section in
            section.kind == kind || section.kind == nil || !section.other.isEmpty
                || section.groups.contains { $0.title != nil || !$0.entries.isEmpty }
        }
        if let index = kept.firstIndex(where: { $0.kind == kind }) {
            kept.replaceSubrange(index...index, with: owned)
        } else {
            kept += owned
        }
        return text(of: kept, prelude: existing.prelude, format: format)
    }

    /// A retry after the archive was saved can still find the migrated lines in the active file.
    mutating func takeArchive(_ kind: TaskSection, of other: TaskDocument) {
        guard let here = sections.firstIndex(where: { $0.kind == kind }),
              let theirs = other.sections.first(where: { $0.kind == kind }) else { return }
        let inline = sections[here]
        sections[here] = theirs
        for group in inline.groups {
            if let index = sections[here].groups.firstIndex(where: { $0.title == group.title }) {
                var matched = sections[here].groups[index].entries
                let missing = group.entries.filter { entry in
                    guard let index = matched.firstIndex(of: entry) else { return true }
                    matched.remove(at: index)
                    return false
                }
                sections[here].groups[index].entries.insert(contentsOf: missing, at: 0)
            } else {
                sections[here].groups.append(group)
            }
        }
        sections[here].other = inline.other.filter { !theirs.other.contains($0) } + theirs.other
    }

    /// A file: an empty line between sections, none between tasks.
    private func text(of sections: [Section], prelude: [String], format: TaskFileFormat) -> String {
        var metadata = prelude
        var lines = [""]
        if metadata.first == "---", let end = metadata.dropFirst().firstIndex(of: "---") {
            lines = Array(metadata[...end]) + [""]
            metadata.removeFirst(end + 1)
        }
        while metadata.first?.isEmpty == true { metadata.removeFirst() }
        lines += [format.formatMarker, format.checkboxFormatMarker] + metadata + [""]
        for section in sections {
            lines.append(Self.sectionPrefix + section.title)
            switch section.kind {
            case .soon:
                Self.writePool(section, format: format, to: &lines)
            case .done:
                Self.writeDone(section, format: format, to: &lines)
            default:
                for group in section.groups { Self.write(group, format: format, to: &lines) }
            }
            lines += section.other
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func writePool(_ section: Section, format: TaskFileFormat, to lines: inout [String]) {
        let entries = section.groups.filter { $0.title == nil }.flatMap(\.entries)
        let pooled = entries.filter(\.inTodayPool)
        let tag = { (entry: TaskEntry) in entry.poolSection ?? entry.routine ?? format.pool.restSection }
        let standard = format.pool.sectionOrder.map(PoolSectionTag.title(ofTag:))
        var headings = section.poolHeadings.isEmpty ? standard : section.poolHeadings
        var used = Set(headings.map(PoolSectionTag.tag(ofTitle:)))
        for entry in pooled where used.insert(tag(entry)).inserted { headings.append(PoolSectionTag.title(ofTag: tag(entry))) }

        lines.append(groupPrefix + format.pool.heading)
        for title in headings {
            let section = PoolSectionTag.tag(ofTitle: title)
            lines.append(poolSectionPrefix + title)
            for entry in pooled where tag(entry) == section { write(entry, depth: 0, format: format, to: &lines) }
        }
        lines.append(groupPrefix + format.pool.outsideHeading)
        for entry in entries where !entry.inTodayPool { write(entry, depth: 0, format: format, to: &lines) }
        for group in section.groups where group.title != nil { write(group, format: format, to: &lines) }
    }

    private static func writeDone(_ section: Section, format: TaskFileFormat, to lines: inout [String]) {
        let entries = section.groups.flatMap(\.entries)
        for day in Set(entries.compactMap(\.completed)).sorted(by: >) {
            lines.append(groupPrefix + day.isoString)
            for entry in entries where entry.completed == day { write(entry, depth: 0, format: format, to: &lines) }
        }
        // Legacy entries can lack a completion date. Keep their contents and give them no fabricated date.
        let undated = entries.filter { $0.completed == nil }
        if !undated.isEmpty {
            lines.append(groupPrefix + format.pool.undatedDoneHeading)
            for entry in undated { write(entry, depth: 0, format: format, to: &lines) }
        }
    }

    private static func write(_ group: Group, format: TaskFileFormat, to lines: inout [String]) {
        if let title = group.title { lines.append(groupPrefix + title) }
        for entry in group.entries { write(entry, depth: 0, format: format, to: &lines) }
    }

    private static func write(_ entry: TaskEntry, depth: Int, format: TaskFileFormat, to lines: inout [String]) {
        let indent = String(repeating: format.indent, count: depth)
        lines.append(indent + entry.line(format: format, writesPoolTags: false, writesCompletion: false))
        for line in entry.note { lines.append(line.isEmpty ? "" : indent + format.indent + line) }
        for child in entry.children { write(child, depth: depth + 1, format: format, to: &lines) }
    }

    private static func indent(of line: String, format: TaskFileFormat) -> Int {
        line.prefix { $0.isWhitespace }.reduce(0) { $0 + ($1 == "\t" ? format.indent.count : 1) }
    }

    private static func append(_ entry: TaskEntry, under keys: [Int], in entries: inout [TaskEntry]) {
        guard let key = keys.first else {
            entries.append(entry)
            return
        }
        append(entry, under: Array(keys.dropFirst()), in: &entries[key].children)
    }

    private static func entries(at keys: [Int], in entries: [TaskEntry]) -> [TaskEntry] {
        guard let key = keys.first else { return entries }
        return Self.entries(at: Array(keys.dropFirst()), in: entries[key].children)
    }

    private static func update(_ keys: [Int], in entries: inout [TaskEntry], _ change: (inout TaskEntry) -> Void) {
        guard let key = keys.first else { return }
        if keys.count == 1 { change(&entries[key]) } else { update(Array(keys.dropFirst()), in: &entries[key].children, change) }
    }

    /// An empty line at the end of a text belongs to the file's layout, not to the text.
    private static func trimmingNotes(_ entry: TaskEntry) -> TaskEntry {
        var entry = entry
        while entry.note.last?.isEmpty == true { entry.note.removeLast() }
        entry.children = entry.children.map(trimmingNotes)
        return entry
    }
}

extension TaskDocument {
    /// Every entry of a section with its parent, depth first. The parent comes with the date it stands on (`following`);
    /// `list`: in Lists, the heading of the list it stands in.
    func walk(_ visit: (TaskEntry, _ section: TaskSection, _ parent: TaskEntry?, _ index: Int) -> Void) {
        func descend(_ entries: [TaskEntry], _ section: TaskSection, _ parent: TaskEntry?) {
            for (index, entry) in entries.enumerated() {
                visit(entry, section, parent, index)
                descend(entry.children, section, entry.following(parent))
            }
        }
        for section in sections {
            guard let kind = section.kind else { continue }
            for group in section.groups { descend(group.entries, kind, nil) }
        }
    }

    /// The entry with that id.
    func entry(id: String) -> TaskEntry? {
        var found: TaskEntry?
        walk { entry, _, _, _ in if found == nil, entry.id == id { found = entry } }
        return found
    }

    /// The line of the item with that id that is not a day in Done.
    func openLine(of id: String) -> TaskEntry? {
        var found: TaskEntry?
        walk { entry, section, _, _ in if found == nil, entry.id == id, section != .done, entry.completed == nil { found = entry } }
        return found
    }

    /// Takes the first entry `matches` accepts out of the file, with its children, and says where it was.
    /// `nested`: false looks only at lines under no parent, so a subtask stays with its parent.
    mutating func remove(nested: Bool = true, in onlySection: TaskSection? = nil,
                         where matches: (TaskEntry) -> Bool) -> (entry: TaskEntry, section: TaskSection)? {
        func take(_ entries: inout [TaskEntry]) -> TaskEntry? {
            if let index = entries.firstIndex(where: matches) { return entries.remove(at: index) }
            guard nested else { return nil }
            for index in entries.indices {
                if let found = take(&entries[index].children) { return found }
            }
            return nil
        }
        for section in sections.indices {
            guard let kind = sections[section].kind, onlySection == nil || onlySection == kind else { continue }
            for group in sections[section].groups.indices {
                if let found = take(&sections[section].groups[group].entries) { return (found, kind) }
            }
        }
        return nil
    }

    /// Changes the entry with that id where it stands.
    @discardableResult
    mutating func update(id: String, in onlySection: TaskSection? = nil, _ change: (inout TaskEntry) -> Void) -> Bool {
        func apply(_ entries: inout [TaskEntry]) -> Bool {
            for index in entries.indices {
                if entries[index].id == id {
                    change(&entries[index])
                    return true
                }
                if apply(&entries[index].children) { return true }
            }
            return false
        }
        for section in sections.indices where onlySection == nil || sections[section].kind == onlySection {
            for group in sections[section].groups.indices where apply(&sections[section].groups[group].entries) { return true }
        }
        return false
    }

    /// Puts an entry in a section, in its first group: at the top (Done, newest first) or at the end. In Lists, `list`
    /// names the heading it goes under, made at the end when there is none yet.
    mutating func insert(_ entry: TaskEntry, into section: TaskSection, at index: Int) {
        guard let sectionIndex = sections.firstIndex(where: { $0.kind == section }) else { return }
        let group: Int
        if section == .done, let date = entry.completed {
            if let existing = sections[sectionIndex].groups.firstIndex(where: { $0.title == date.isoString }) {
                group = existing
            } else {
                group = sections[sectionIndex].groups.count
                sections[sectionIndex].groups.append(Group(title: date.isoString))
            }
        } else {
            group = 0
        }
        let count = sections[sectionIndex].groups[group].entries.count
        sections[sectionIndex].groups[group].entries.insert(entry, at: min(max(0, index), count))
    }

    mutating func insert(_ entry: TaskEntry, into section: TaskSection, atTop: Bool = false) {
        guard let index = sections.firstIndex(where: { $0.kind == section }) else { return }
        let group = 0
        if atTop {
            sections[index].groups[group].entries.insert(entry, at: 0)
        } else {
            sections[index].groups[group].entries.append(entry)
        }
    }

    /// Puts an entry under the one with the id `parent`; false when there is none.
    mutating func insert(_ entry: TaskEntry, under parent: String, at spot: Int? = nil) -> Bool {
        update(id: parent) { owner in
            let index = max(0, min(spot ?? owner.children.count, owner.children.count))
            owner.children.insert(entry, at: index)
        }
    }
}
