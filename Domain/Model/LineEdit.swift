import Foundation

/// A run of changed lines, indexed in the original text.
struct LineEdit: Equatable, Sendable {
    let range: Range<Int>
    let replacement: [String]

    static func between(_ base: [String], and revised: [String]) -> [LineEdit] {
        let difference = revised.difference(from: base)
        var removed = Set<Int>()
        var inserted: [Int: String] = [:]
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, let line, _): inserted[offset] = line
            }
        }

        var result: [LineEdit] = []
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
                result.append(LineEdit(range: start..<old, replacement: replacement))
            }
            old += 1
            new += 1
        }
        return result
    }
}
