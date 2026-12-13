import Foundation

enum MarkdownMerge {
    static func combine(base: String, _ first: String, _ second: String) -> String? {
        if first == second || second == base { return first }
        if first == base { return second }
        let original = base.components(separatedBy: "\n")
        let ours = LineEdit.between(original, and: first.components(separatedBy: "\n"))
        let theirs = LineEdit.between(original, and: second.components(separatedBy: "\n"))
        var combined = ours
        for edit in theirs where !ours.contains(edit) {
            guard !ours.contains(where: { overlaps($0, edit) }) else { return nil }
            combined.append(edit)
        }
        return applying(combined, to: original)
    }

    /// Applies an edit to the exact source that produced the parsed baseline. An overlapping difference here
    /// belongs to that source's formatting. Changes from another writer go through combine instead.
    static func apply(_ revised: String, to source: String, parsed baseline: String) -> String {
        let lines = baseline.components(separatedBy: "\n")
        let edits = LineEdit.between(lines, and: revised.components(separatedBy: "\n"))
        let formatting = LineEdit.between(lines, and: source.components(separatedBy: "\n")).flatMap { change in
            guard change.range.count == change.replacement.count else { return [change] }
            return zip(change.range, change.replacement).map { index, line in
                LineEdit(range: index..<(index + 1), replacement: [line])
            }
        }
        let retained = formatting.filter { format in
            !edits.contains { edit in
                if format.range.isEmpty && edit.range.isEmpty { return format.range == edit.range }
                return format.range.overlaps(edit.range)
                    || (format.range.isEmpty && edit.range.contains(format.range.lowerBound))
                    || (edit.range.isEmpty && edit.range.lowerBound > format.range.lowerBound
                        && format.range.contains(edit.range.lowerBound))
            }
        }
        return applying(edits + retained, to: lines)
    }

    private static func applying(_ edits: [LineEdit], to original: [String]) -> String {
        var lines = original
        for edit in edits.sorted(by: { ($0.range.lowerBound, $0.range.upperBound) > ($1.range.lowerBound, $1.range.upperBound) }) {
            lines.replaceSubrange(edit.range, with: edit.replacement)
        }
        return lines.joined(separator: "\n")
    }

    private static func overlaps(_ a: LineEdit, _ b: LineEdit) -> Bool {
        if a.range.isEmpty, b.range.isEmpty { return a.range.lowerBound == b.range.lowerBound }
        if a.range.isEmpty { return insertion(a, touches: b.range) }
        if b.range.isEmpty { return insertion(b, touches: a.range) }
        return a.range.overlaps(b.range)
    }

    private static func insertion(_ edit: LineEdit, touches range: Range<Int>) -> Bool {
        let offset = edit.range.lowerBound
        if range.lowerBound < offset, offset < range.upperBound { return true }
        // An indented insertion at a changed line may belong to that task, not to its neighbour.
        return offset == range.upperBound && edit.replacement.contains {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.first?.isWhitespace == true
        }
    }
}
