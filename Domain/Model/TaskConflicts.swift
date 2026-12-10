import Foundation

/// Finds fields edited both in the app and elsewhere since the app read the item.
/// List edits are deltas and merge by themselves.
enum TaskConflicts {
    static func fields(_ edits: [TaskEdit], seen: TaskItem, latest: TaskItem) -> [TaskField] {
        var result: [TaskField] = []
        for edit in edits where !edit.mergesByItself {
            let field = edit.field
            if seen.value(of: field) != latest.value(of: field), !result.contains(field) { result.append(field) }
        }
        return result
    }
}
