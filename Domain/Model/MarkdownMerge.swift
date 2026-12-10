import Foundation

enum MarkdownMerge {
    private struct Edit: Equatable {
        var range: Range<Int>
        var replacement: [String]
    }

    static func combine(base: String, _ first: String, _ second: String) -> String? {
        if first == second || second == base { return first }
        if first == base { return second }
        let original = base.components(separatedBy: "\n")
        let ours = edits(from: original, to: first.components(separatedBy: "\n"))
        let theirs = edits(from: original, to: second.components(separatedBy: "\n"))
        var combined = ours
        for edit in theirs where !ours.contains(edit) {
            guard !ours.contains(where: { overlaps($0, edit) }) else { return nil }
            combined.append(edit)
        }
        var lines = original
        for edit in combined.sorted(by: { ($0.range.lowerBound, $0.range.upperBound) > ($1.range.lowerBound, $1.range.upperBound) }) {
            lines.replaceSubrange(edit.range, with: edit.replacement)
        }
        return lines.joined(separator: "\n")
    }

    private static func overlaps(_ a: Edit, _ b: Edit) -> Bool {
        if a.range.isEmpty, b.range.isEmpty { return a.range.lowerBound == b.range.lowerBound }
        if a.range.isEmpty { return insertion(a, touches: b.range) }
        if b.range.isEmpty { return insertion(b, touches: a.range) }
        return a.range.overlaps(b.range)
    }

    private static func insertion(_ edit: Edit, touches range: Range<Int>) -> Bool {
        let offset = edit.range.lowerBound
        if range.lowerBound < offset, offset < range.upperBound { return true }
        // An indented insertion at a changed line may belong to that task, not to its neighbour.
        return offset == range.upperBound && edit.replacement.contains {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.first?.isWhitespace == true
        }
    }

    private static func edits(from base: [String], to revised: [String]) -> [Edit] {
        let difference = revised.difference(from: base)
        var removed = Set<Int>()
        var inserted: [Int: String] = [:]
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, let line, _): inserted[offset] = line
            }
        }

        var result: [Edit] = []
        var old = 0
        var new = 0
        while old < base.count || new < revised.count {
            let start = old
            var replacement: [String] = []
            while removed.contains(old) { old += 1 }
            while let line = inserted[new] {
                replacement.append(line)
                new += 1
            }
            if old != start || !replacement.isEmpty {
                result.append(Edit(range: start..<old, replacement: replacement))
            }
            old += 1
            new += 1
        }
        return result
    }
}
