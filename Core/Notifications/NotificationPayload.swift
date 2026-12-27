import Foundation

/// `userInfo` keys and category ids shared by the scheduler, the notification delegate and the widgets (which clear
/// notifications of a day that is over).
enum NotificationPayload {
    static let prefix = "sp|"
    static let kindKey = "kind"
    static let taskKey = "task"
    static let occurrenceDayKey = "occurrenceDay"
    static let dayKey = "day"
    static let reminderKey = "reminder"
    static let eventKey = "event"
    /// The event's start, seconds since 1970: a repeating event shares its identifier with its other occurrences.
    static let eventStartKey = "eventStart"
    /// The notification's key (`PlannedNotification.key`): with its day, what a snooze remembers.
    static let keyKey = "key"
    static let habitCategory = "habit"
    static let quantityHabitCategory = "habit.quantity"
    static let setQuantityAction = "habit.setQuantity"
    static let taskCategory = "task"
    static let reminderCategory = "reminder"
    static let eventCategory = "event"
    static let recurringEventCategory = "event.recurring"
}
