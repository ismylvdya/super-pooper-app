import Foundation

struct OverdueRepeat: Sendable {
    let original: PlannedNotification
    let interval: TimeInterval
}

enum OverdueRepeats {
    /// One system repeat per overdue slot. The next sync cancels it once the slot is no longer eligible.
    static func plan(_ today: [PlannedNotification], minutes: Int, context: DayContext) -> [OverdueRepeat] {
        guard minutes > 0 else { return [] }
        let interval = TimeInterval(minutes) * 60
        guard context.now.addingTimeInterval(interval) < context.dayEnd else { return [] }

        var seen: Set<String> = []
        return today.compactMap { note in
            guard (note.kind == .habit || note.kind == .task), note.day == context.today,
                  note.fireDate <= context.now, seen.insert(note.key).inserted else { return nil }
            let original = note.kind == .habit && !note.isMoved ? note.identified(as: note.key) : note
            return OverdueRepeat(original: original, interval: interval)
        }
    }
}
