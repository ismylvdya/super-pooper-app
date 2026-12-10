@preconcurrency import UserNotifications

/// Local notifications behind a protocol (the planner decides what, this only talks to iOS).
protocol NotificationScheduling: Sendable {
    func access() async -> SourceAccess
    func requestAccess() async -> Bool
    func registerCategories(_ registry: ActionRegistry, habitActionsEnabled: Bool)
    /// Makes the pending set equal to `planned`; delivered notifications whose source is gone,
    /// done or moved (not in `stillValid`, i.e. today's plan including past times) are removed.
    /// `immediate`: alerts whose time already passed without a notification (moved into the past), sent now.
    func sync(planned: [PlannedNotification], stillValid: [PlannedNotification], now immediate: [PlannedNotification]) async
    func removeAll() async
    /// Puts a notification the user swiped away or tapped back into Notification Center (silently), under an
    /// identifier of its own: it never takes the place of the pending request of the same slot (tomorrow's).
    func restore(_ request: UNNotificationRequest) async
    /// Takes a shown notification out of Notification Center (it was snoozed), with a copy put back that may still wait.
    func remove(shown identifier: String) async
}

struct UserNotificationScheduler: NotificationScheduling {
    let calendar: CalendarSource
    let rules: RulesConfig.Notifications
    let icons: IconSet
    /// The words under the title, by what the notification is about.
    let bodyText: @Sendable (PlannedNotification.Subject) -> String
    /// The words of an action button, by its title key in `actions.json`.
    let actionTitle: @Sendable (String) -> String
    /// The picture of habit notifications; nil = none.
    var habitIcon: NotificationIcon?
    var center: NotificationCenterClient = SystemNotificationCenter()

    func access() async -> SourceAccess {
        switch await center.authorizationStatus() {
        case .authorized, .provisional, .ephemeral: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func registerCategories(_ registry: ActionRegistry, habitActionsEnabled: Bool) {
        func category(_ id: String, _ menu: ActionMenu, allowsMarks: Bool = true) -> UNNotificationCategory {
            let actions = registry.actions(in: menu).filter { allowsMarks || !$0.id.setsHabitMark }.map { definition in
                let icon: UNNotificationActionIcon
                if registry.menus[menu].habitMarks, let mark = HabitMarkIcon.icon(for: definition.id) {
                    icon = HabitMarkIcon.symbol(for: definition.id).map { UNNotificationActionIcon(systemImageName: icons[$0]) }
                        ?? UNNotificationActionIcon(templateImageName: icons[mark])
                } else {
                    icon = UNNotificationActionIcon(systemImageName: definition.icon)
                }
                return UNNotificationAction(identifier: definition.id.rawValue,
                                            title: actionTitle(definition.title),
                                            options: definition.destructive ? [.destructive] : [],
                                            icon: icon)
            }
            return UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], options: [.customDismissAction])
        }
        func habitCategory(_ id: String, allowsMarks: Bool) -> UNNotificationCategory {
            habitActionsEnabled ? category(id, .habitNotification, allowsMarks: allowsMarks)
                : UNNotificationCategory(identifier: id, actions: [], intentIdentifiers: [], options: [.customDismissAction])
        }
        center.setNotificationCategories([
            habitCategory(NotificationPayload.habitCategory, allowsMarks: true),
            habitCategory(NotificationPayload.quantityHabitCategory, allowsMarks: false),
            category(NotificationPayload.taskCategory, .taskNotification),
            category(NotificationPayload.reminderCategory, .reminderNotification),
            category(NotificationPayload.eventCategory, .eventNotification),
        ])
    }

    /// Pending requests are compared by identifier and fire time: a habit's slot identifier stays the
    /// same from day to day, and a moved item must be rescheduled even when its identifier did not change. Notifications
    /// put back after a swipe (pending for a moment, then shown) are kept like shown ones: while their item is still open.
    func sync(planned: [PlannedNotification], stillValid: [PlannedNotification], now immediate: [PlannedNotification]) async {
        let ours = await center.pendingRequests().filter { $0.identifier.hasPrefix(NotificationPayload.prefix) }
        let restoring = ours.filter { NotificationIdentifier.isRestored($0.identifier) }
        let pending = ours.filter { !NotificationIdentifier.isRestored($0.identifier) }
        let wanted = Dictionary(planned.map { (identifier(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        let current = Dictionary(pending.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let outdated = current.filter { id, request in
            guard let want = wanted[id] else { return true }
            if request.content.categoryIdentifier != categoryIdentifier(for: want) { return true }
            return fireDate(of: request).map { abs($0.timeIntervalSince(want.fireDate)) > rules.fireTimeToleranceSeconds } ?? true
        }
        center.removePendingRequests(withIdentifiers: Array(outdated.keys))
        // What comes right away first: a newer plan does not bring it again.
        for notification in immediate {
            let content = self.content(for: notification)
            try? await center.add(UNNotificationRequest(identifier: NotificationIdentifier.late(identifier(for: notification)),
                                                        content: content, trigger: nil))
        }
        for notification in planned {
            // A newer plan is waiting: it will add what is still missing.
            if Task.isCancelled { return }
            let id = identifier(for: notification)
            guard current[id] == nil || outdated[id] != nil else { continue }
            try? await center.add(request(for: notification))
        }

        // Shown ones stay only while their item is still open for their day (identifier + day); one put back gives way to
        // a newer notification of its slot, as a shown one is replaced by it.
        let valid = Set(stillValid.flatMap { notification in
            let id = identifier(for: notification)
            return [id, NotificationIdentifier.late(id)].map { $0 + "#" + notification.day.isoString }
        })
        let delivered = await center.deliveredRequests().filter { $0.identifier.hasPrefix(NotificationPayload.prefix) }
        let isValid = { (request: UNNotificationRequest) -> Bool in
            let day = request.content.userInfo[NotificationPayload.dayKey] as? String ?? ""
            return valid.contains(NotificationIdentifier.shown(request.identifier) + "#" + day)
        }
        let validDelivered = delivered.filter(isValid)
        let shownAgain = Set(validDelivered.map(\.identifier).filter { !NotificationIdentifier.isRestored($0) })
        // A newer delivered repeat takes the place of earlier ones for the same item and day.
        let latest = Dictionary(validDelivered.map { (key(of: $0), NotificationIdentifier.round($0.identifier)) }, uniquingKeysWith: max)
        let isStale = { (request: UNNotificationRequest) -> Bool in
            let shown = NotificationIdentifier.shown(request.identifier)
            return !isValid(request) || (shown != request.identifier && shownAgain.contains(shown))
                || NotificationIdentifier.round(request.identifier) < (latest[key(of: request)] ?? 0)
        }
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter(isStale).map(\.identifier))
        center.removePendingRequests(withIdentifiers: restoring.filter(isStale).map(\.identifier))
    }

    /// What a request is about, with its day: the notifications of one item on one day.
    private func key(of request: UNNotificationRequest) -> String {
        let info = request.content.userInfo
        return "\(info[NotificationPayload.keyKey] as? String ?? "")#\(info[NotificationPayload.dayKey] as? String ?? "")"
    }

    /// The moment a pending request was asked for, worked out from its trigger (not from the wall clock).
    private func fireDate(of request: UNNotificationRequest) -> Date? {
        (request.trigger as? UNCalendarNotificationTrigger).flatMap { calendar.current.date(from: $0.dateComponents) }
    }

    func removeAll() async {
        let pending = await center.pendingRequests().map(\.identifier).filter { $0.hasPrefix(NotificationPayload.prefix) }
        center.removePendingRequests(withIdentifiers: pending)
    }

    func restore(_ original: UNNotificationRequest) async {
        guard original.identifier.hasPrefix(NotificationPayload.prefix) else { return }
        let content = (original.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        content.sound = nil
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: rules.restoreDelaySeconds, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: NotificationIdentifier.restored(original.identifier),
                                                    content: content, trigger: trigger))
    }

    func remove(shown identifier: String) async {
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingRequests(withIdentifiers: [NotificationIdentifier.restored(identifier)])
    }

    /// Habits keep one identifier per time slot (the new day's notification replaces the old one);
    /// everything else carries its fire time, so a moved item gets a fresh notification.
    private func identifier(for notification: PlannedNotification) -> String {
        if notification.kind == .habit, notification.id == notification.key { return NotificationPayload.prefix + notification.id }
        return "\(NotificationPayload.prefix)\(notification.id)@\(Int(notification.fireDate.timeIntervalSince1970))"
    }

    private func request(for notification: PlannedNotification) -> UNNotificationRequest {
        let content = content(for: notification)
        let trigger = UNCalendarNotificationTrigger(dateMatching: NotificationTrigger.components(for: notification, calendar: calendar.current),
                                                    repeats: false)
        return UNNotificationRequest(identifier: identifier(for: notification), content: content, trigger: trigger)
    }

    /// A phone plays the default sound; the simulator, where the app is tested all day, stays quiet.
    private static var alertSound: UNNotificationSound? {
        #if targetEnvironment(simulator)
        nil
        #else
        .default
        #endif
    }

    private func categoryIdentifier(for notification: PlannedNotification) -> String {
        switch notification.kind {
        case .habit: notification.tracksQuantity ? NotificationPayload.quantityHabitCategory : NotificationPayload.habitCategory
        case .task: NotificationPayload.taskCategory
        case .reminder: NotificationPayload.reminderCategory
        case .event: NotificationPayload.eventCategory
        }
    }

    private func content(for notification: PlannedNotification) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.start.map { start in
            "\(bodyText(notification.subject)) \(start.formatted(date: .omitted, time: .shortened))"
        } ?? bodyText(notification.subject)
        content.sound = Self.alertSound
        content.threadIdentifier = notification.key
        if notification.kind == .habit, let icon = habitIcon?.attachment(habitColor: notification.colorHex) {
            content.attachments = [icon]
        }
        content.categoryIdentifier = categoryIdentifier(for: notification)
        content.userInfo = [
            NotificationPayload.kindKey: notification.kind.rawValue,
            NotificationPayload.taskKey: notification.taskName ?? "",
            NotificationPayload.dayKey: notification.day.isoString,
            NotificationPayload.reminderKey: notification.reminderID ?? "",
            NotificationPayload.eventKey: notification.eventID ?? "",
            NotificationPayload.eventStartKey: notification.start?.timeIntervalSince1970 ?? 0,
            NotificationPayload.keyKey: notification.key,
        ]
        return content
    }
}
