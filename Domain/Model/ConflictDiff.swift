import Foundation

/// Aligns changed lines of every version against the same reference.
struct ConflictDiff: Sendable {
    struct Line: Equatable, Sendable {
        enum Change: Equatable, Sendable { case added, modified }

        let number: Int
        let text: String
        let change: Change
    }

    struct Row: Sendable {
        let lines: [Line?]
    }

    let rows: [Row]
    var hasChanges: Bool { !rows.isEmpty || differsAtEndOfFile }
    let differsAtEndOfFile: Bool
    let lineNumberDigits: Int

    /// Empty or missing text is an empty column. A nil column is unavailable and does not produce deletions.
    init(texts: [String?]) {
        let versions = texts.map { $0.map(Self.split) }
        let reference = versions.firstIndex(where: { $0 != nil })
        let original = reference.flatMap { versions[$0] } ?? []
        lineNumberDigits = String(versions.compactMap { $0?.count }.max() ?? 0).count
        let columns = versions.enumerated().map { index, lines -> Alignment? in
            guard let lines else { return nil }
            return Alignment(base: original, revised: lines, isReference: index == reference)
        }

        let readable = versions.indices.filter { versions[$0] != nil }
        func changedRow(_ source: [SourceLine?]) -> Row? {
            let values = Set(readable.map { source[$0]?.text })
            guard values.count > 1 else { return nil }
            let change: Line.Change = values.compactMap { $0 }.count > 1 ? .modified : .added
            return Row(lines: source.map { $0.map { Line(number: $0.number, text: $0.text, change: change) } })
        }

        var rows: [Row] = []
        for anchor in 0...original.count {
            let insertions = columns.map { $0?.insertions[anchor] ?? [] }
            for offset in 0..<(insertions.map(\.count).max() ?? 0) {
                if let row = changedRow(insertions.map({ $0.indices.contains(offset) ? $0[offset] : nil })) {
                    rows.append(row)
                }
            }
            if original.indices.contains(anchor), let row = changedRow(columns.map({ $0?.atReference[anchor] })) {
                rows.append(row)
            }
        }

        self.rows = rows
        let endings = Set(texts.compactMap { $0.map { $0.last?.isNewline == true } })
        differsAtEndOfFile = endings.count > 1
    }

    private static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private struct SourceLine {
        let number: Int
        let text: String
    }

    private struct Alignment {
        var atReference: [SourceLine?]
        var insertions: [Int: [SourceLine]] = [:]

        init(base: [String], revised: [String], isReference: Bool) {
            atReference = Array(repeating: nil, count: base.count)
            let edits = isReference ? [] : LineEdit.between(base, and: revised)
            var original = 0
            var other = 0
            for edit in edits {
                while original < edit.range.lowerBound {
                    atReference[original] = SourceLine(number: other + 1, text: revised[other])
                    original += 1
                    other += 1
                }

                for (offset, text) in edit.replacement.enumerated() {
                    let line = SourceLine(number: other + 1, text: text)
                    if offset < edit.range.count {
                        atReference[edit.range.lowerBound + offset] = line
                    } else {
                        insertions[edit.range.upperBound, default: []].append(line)
                    }
                    other += 1
                }
                original = edit.range.upperBound
            }
            while original < base.count {
                atReference[original] = SourceLine(number: other + 1, text: revised[other])
                original += 1
                other += 1
            }
        }
    }
}
