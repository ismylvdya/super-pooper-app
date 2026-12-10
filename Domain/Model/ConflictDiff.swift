import Foundation

/// Aligns every version to the same reference so line numbers and context agree across columns.
struct ConflictDiff: Sendable {
    struct Line: Equatable, Sendable {
        enum Change: Equatable, Sendable { case context, removed, added }

        let number: Int
        let text: String
        var change: Change = .context
    }

    struct Row: Sendable {
        var lines: [Line?]
        var isChanged: Bool { lines.contains { $0.map { $0.change != .context } ?? false } }
    }

    struct Block: Identifiable, Sendable {
        let id: Int
        let rows: Range<Int>
        let isContext: Bool
    }

    let rows: [Row]
    let blocks: [Block]
    let hasChanges: Bool
    let differsAtEndOfFile: Bool
    let lineNumberDigits: Int

    /// Empty or missing text is an empty column. A nil column is unavailable and does not produce deletions.
    init(texts: [String?], context: Int = 3) {
        let versions = texts.map { $0.map(Self.split) }
        let reference = versions.firstIndex(where: { $0 != nil })
        let original = reference.flatMap { versions[$0] } ?? []
        lineNumberDigits = String(versions.compactMap { $0?.count }.max() ?? 0).count
        let columns = versions.enumerated().map { index, lines -> Alignment? in
            guard let lines else { return nil }
            return Alignment(base: original, revised: lines, isReference: index == reference)
        }

        var rows: [Row] = []
        for anchor in 0...original.count {
            let insertions = columns.map { $0?.insertions[anchor] ?? [] }
            for offset in 0..<(insertions.map(\.count).max() ?? 0) {
                rows.append(Row(lines: insertions.map { $0.indices.contains(offset) ? $0[offset] : nil }))
            }
            guard original.indices.contains(anchor), let reference else { continue }
            var lines = columns.map { $0?.atReference[anchor] }
            if columns.contains(where: { alignment in
                guard let alignment else { return false }
                return alignment.atReference[anchor]?.change != .context
            }) {
                lines[reference]?.change = .removed
            }
            rows.append(Row(lines: lines))
        }

        self.rows = rows
        let changes = rows.indices.filter { rows[$0].isChanged }
        let endings = Set(texts.compactMap { $0.map { $0.last?.isNewline == true } })
        differsAtEndOfFile = endings.count > 1
        hasChanges = !changes.isEmpty || differsAtEndOfFile
        blocks = Self.partition(rows: rows.count, changed: changes, context: max(0, context))
    }

    private static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private static func partition(rows: Int, changed: [Int], context: Int) -> [Block] {
        guard !changed.isEmpty else { return [] }
        var visible: [Range<Int>] = []
        for index in changed {
            let range = max(index - context, 0)..<min(index + context + 1, rows)
            if let previous = visible.last, previous.upperBound >= range.lowerBound {
                visible[visible.count - 1] = previous.lowerBound..<range.upperBound
            } else {
                visible.append(range)
            }
        }

        var blocks: [Block] = []
        var end = 0
        for range in visible {
            if end < range.lowerBound { blocks.append(Block(id: end, rows: end..<range.lowerBound, isContext: true)) }
            blocks.append(Block(id: range.lowerBound, rows: range, isContext: false))
            end = range.upperBound
        }
        if end < rows { blocks.append(Block(id: end, rows: end..<rows, isContext: true)) }
        return blocks
    }

    private struct Alignment {
        var atReference: [Line?]
        var insertions: [Int: [Line]] = [:]

        init(base: [String], revised: [String], isReference: Bool) {
            atReference = Array(repeating: nil, count: base.count)
            let edits = isReference ? [] : LineEdit.between(base, and: revised)
            var original = 0
            var other = 0
            for edit in edits {
                while original < edit.range.lowerBound {
                    atReference[original] = Line(number: other + 1, text: revised[other])
                    original += 1
                    other += 1
                }

                for (offset, text) in edit.replacement.enumerated() {
                    let line = Line(number: other + 1, text: text, change: .added)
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
                atReference[original] = Line(number: other + 1, text: revised[other])
                original += 1
                other += 1
            }
        }
    }
}
