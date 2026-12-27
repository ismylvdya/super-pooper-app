import Foundation

/// An alert deferred by its key and original logical day.
struct NotificationSnooze: Codable, Hashable, Sendable {
    struct Slot: Hashable, Sendable {
        let key: String
        let day: LocalDate
    }

    let key: String
    let day: LocalDate
    let until: Date
    var alert: PlannedNotification? = nil
}

enum NotificationSnoozing {
    static func notifications(_ snoozes: [NotificationSnooze], valid: [PlannedNotification],
                              context: DayContext, remainsOpen: (PlannedNotification) -> Bool = { _ in true }) -> [PlannedNotification] {
        snoozes.compactMap { snooze in
            let current = valid.first { $0.key == snooze.key && $0.day == snooze.day }
            if let alert = snooze.alert {
                guard current != nil || snooze.day < context.today && remainsOpen(alert) else { return nil }
                return (current ?? alert).snoozed(until: snooze.until, deliveryDay: context.logicalDay(of: snooze.until))
            }
            guard snooze.day == context.today, snooze.until < context.dayEnd else { return nil }
            return current?.snoozed(until: snooze.until)
        }
    }

    static func adding(_ snooze: NotificationSnooze, to snoozes: [NotificationSnooze], context: DayContext) -> [NotificationSnooze] {
        current(snoozes, context: context).filter {
            $0.key != snooze.key || ($0.day != snooze.day && context.logicalDay(of: $0.until) != snooze.day)
        } + [snooze]
    }

    /// Snooze on a task's notification of today makes `until` the task's own time: its line and its notification keep
    /// telling the same time. Not past the end of today.
    static func writesTime(_ notification: PlannedNotification, until: Date, context: DayContext) -> Bool {
        notification.kind == .task && notification.day == context.today && until < context.dayEnd
    }

    /// Snooze on a habit's notification moves its block on today's timeline to the moment the notification comes again
    /// (`until`), for today only, so the timeline and the notification tell the same time; the notification follows the
    /// block (`NotificationPlanner`). Nil for anything else (only an event's or reminder's notification comes again), a
    /// notification of another day, or a moment past the end of today.
    static func moves(snoozing notification: PlannedNotification, of task: TaskItem, until: Date, today: TodayTimes,
                      context: DayContext) -> [TimeMove]? {
        guard notification.kind == .habit, let slot = notification.slot, notification.day == context.today,
              until < context.dayEnd else { return nil }
        return today.moving(task, slot: slot, to: LocalTime(until, in: context.calendar))
    }

    /// The snoozes still of today or later.
    static func current(_ snoozes: [NotificationSnooze], context: DayContext) -> [NotificationSnooze] {
        snoozes.filter { snooze in
            let lastDay = snooze.alert == nil ? snooze.day : context.logicalDay(of: snooze.until)
            return !StaleNotifications.isOver(lastDay, today: context.today)
        }
    }
}
