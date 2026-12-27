@preconcurrency import UserNotifications

/// Local notifications behind a protocol (the planner decides what, this only talks to iOS).
protocol NotificationScheduling: Sendable {
    func access() async -> SourceAccess
    func requestAccess() async -> Bool
    func registerCategories(_ registry: ActionRegistry, habitActionsEnabled: Bool, snoozeTitle: String)
    /// Makes the pending set equal to `planned`; delivered notifications whose source is gone,
    /// done or moved (not in `stillValid`, i.e. today's plan including past times) are removed.
    /// `immediate`: alerts whose time already passed without a notification (moved into the past), sent now.
    func sync(planned: [PlannedNotification], stillValid: [PlannedNotification], now immediate: [PlannedNotification],
              overdue: [OverdueRepeat]) async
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

    func registerCategories(_ registry: ActionRegistry, habitActionsEnabled: Bool, snoozeTitle: String) {
        func category(_ id: String, _ menu: ActionMenu, deleteEventTitle: String? = nil) -> UNNotificationCategory {
            let actions = registry.actions(in: menu).compactMap { definition -> UNNotificationAction? in
                let isQuantity = id == NotificationPayload.quantityHabitCategory
                if isQuantity, definition.id.setsHabitMark, definition.id != .done { return nil }
                let icon: UNNotificationActionIcon
                if registry.menus[menu].habitMarks, let mark = HabitMarkIcon.icon(for: definition.id) {
                    icon = HabitMarkIcon.symbol(for: definition.id).map { UNNotificationActionIcon(systemImageName: icons[$0]) }
                        ?? UNNotificationActionIcon(templateImageName: icons[mark])
                } else {
                    icon = UNNotificationActionIcon(systemImageName: definition.icon)
                }
                if isQuantity, definition.id == .done {
                    return UNNotificationAction(identifier: NotificationPayload.setQuantityAction,
                                                title: actionTitle("notification.setQuantity"), options: [.foreground], icon: icon)
                }
                let titleKey = definition.id == .deleteEvent ? deleteEventTitle ?? definition.title : definition.title
                return UNNotificationAction(identifier: definition.id.rawValue,
                                            title: definition.id == .snooze ? snoozeTitle : actionTitle(titleKey),
                                            options: definition.destructive ? [.destructive] : [],
                                            icon: icon)
            }
            return UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], options: [.customDismissAction])
        }
        func habitCategory(_ id: String) -> UNNotificationCategory {
            habitActionsEnabled ? category(id, .habitNotification)
                : UNNotificationCategory(identifier: id, actions: [], intentIdentifiers: [], options: [.customDismissAction])
        }
        center.setNotificationCategories([
            habitCategory(NotificationPayload.habitCategory),
            habitCategory(NotificationPayload.quantityHabitCategory),
            category(NotificationPayload.taskCategory, .taskNotification),
            category(NotificationPayload.reminderCategory, .reminderNotification),
            category(NotificationPayload.eventCategory, .eventNotification),
            category(NotificationPayload.recurringEventCategory, .eventNotification, deleteEventTitle: "action.deleteEventOccurrence"),
        ])
    }

    /// Pending requests are compared by identifier and fire time: a habit's slot identifier stays the
    /// same from day to day, and a moved item must be rescheduled even when its identifier did not change. Notifications
    /// put back after a swipe (pending for a moment, then shown) are kept like shown ones: while their item is still open.
    func sync(planned: [PlannedNotification], stillValid: [PlannedNotification], now immediate: [PlannedNotification],
              overdue: [OverdueRepeat] = []) async {
        let repeats = Dictionary(overdue.map { (identifier(for: $0.original), $0) }, uniquingKeysWith: { first, _ in first })
        let regular = Dictionary(planned.map { note -> (String, PlannedNotification) in
            let id = identifier(for: note)
            return (repeats[id] == nil ? id : NotificationIdentifier.deferred(id, day: note.day), note)
        }, uniquingKeysWith: { first, _ in first })
        let ours = await center.pendingRequests().filter { $0.identifier.hasPrefix(NotificationPayload.prefix) }
        let restoring = ours.filter { NotificationIdentifier.isRestored($0.identifier) }
        let pending = Dictionary(ours.filter { !NotificationIdentifier.isRestored($0.identifier) }.map { ($0.identifier, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let outdated = pending.filter { id, request in
            if let repeatPlan = repeats[id] {
                return !matches(request, repeatPlan)
            }
            guard let want = regular[id], !(request.trigger?.repeats ?? false),
                  request.content.categoryIdentifier == categoryIdentifier(for: want) else { return true }
            return fireDate(of: request).map { abs($0.timeIntervalSince(want.fireDate)) > rules.fireTimeToleranceSeconds } ?? true
        }
        center.removePendingRequests(withIdentifiers: Array(outdated.keys))

        let repeatSources = Dictionary(repeats.map { id, plan in (slot(of: plan.original), id) }, uniquingKeysWith: { first, _ in first })
        var rearm = Set<String>()
        for notification in immediate {
            let repeatingID = repeatSources[slot(of: notification)]
            let id = repeatingID ?? NotificationIdentifier.late(identifier(for: notification))
            let request = UNNotificationRequest(identifier: id, content: content(for: notification), trigger: nil)
            if (try? await center.add(request)) != nil, let repeatingID { rearm.insert(repeatingID) }
        }

        let valid = Set(stillValid.flatMap { notification in
            let id = identifier(for: notification)
            return [id, NotificationIdentifier.late(id), NotificationIdentifier.deferred(id, day: notification.day)]
                .map { ShownRequest(identifier: $0, day: notification.day.isoString) }
        })
        let delivered = await center.deliveredRequests().filter { $0.identifier.hasPrefix(NotificationPayload.prefix) }
        let isValid = { (request: UNNotificationRequest) -> Bool in
            valid.contains(ShownRequest(identifier: NotificationIdentifier.shown(request.identifier), day: self.day(of: request)))
        }

        // Keep the most recent old card visible across the upgrade, including any silent restored copy.
        let activeSlots = Dictionary(grouping: delivered.filter { isValid($0) || NotificationIdentifier.isLegacyRepeat($0.identifier) },
                                     by: slot(of:))
        var retained = Set<String>()
        var superseded = Set<String>()
        for (id, repeatPlan) in repeats {
            let versions = activeSlots[slot(of: repeatPlan.original)] ?? []
            if versions.contains(where: { $0.identifier == id }) {
                superseded.formUnion(versions.map(\.identifier).filter { $0 != id })
                continue
            }
            guard let preceding = versions.max(by: { NotificationIdentifier.round($0.identifier) < NotificationIdentifier.round($1.identifier) }) else { continue }
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: silentCopy(of: preceding), trigger: nil))
                rearm.insert(id)
                superseded.formUnion(versions.map(\.identifier))
            } catch {
                retained.insert(preceding.identifier)
                superseded.formUnion(versions.map(\.identifier).filter { $0 != preceding.identifier })
            }
        }
        let shown = Set(delivered.filter { isValid($0) && !superseded.contains($0.identifier) }.map(\.identifier))
        let isStale = { (request: UNNotificationRequest) -> Bool in
            superseded.contains(request.identifier) || (!retained.contains(request.identifier) &&
                (!isValid(request) || (NotificationIdentifier.isRestored(request.identifier) &&
                                       shown.contains(NotificationIdentifier.shown(request.identifier)))))
        }
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter(isStale).map(\.identifier))
        center.removePendingRequests(withIdentifiers: restoring.filter {
            isStale($0) || repeatSources[slot(of: $0)] != nil
        }.map(\.identifier))

        for (id, plan) in repeats {
            if Task.isCancelled { return }
            guard pending[id] == nil || outdated[id] != nil || rearm.contains(id) else { continue }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: plan.interval, repeats: true)
            try? await center.add(UNNotificationRequest(identifier: id, content: content(for: plan.original), trigger: trigger))
        }
        for (id, notification) in regular.sorted(by: { $0.value.fireDate < $1.value.fireDate }) {
            if Task.isCancelled { return }
            guard pending[id] == nil || outdated[id] != nil else { continue }
            try? await center.add(request(for: notification, id: id))
        }
    }

    private struct Slot: Hashable {
        let key: String
        let day: String
    }

    private struct ShownRequest: Hashable {
        let identifier: String
        let day: String
    }

    private func day(of request: UNNotificationRequest) -> String {
        request.content.userInfo[NotificationPayload.dayKey] as? String ?? ""
    }

    private func slot(of request: UNNotificationRequest) -> Slot {
        Slot(key: request.content.userInfo[NotificationPayload.keyKey] as? String ?? "", day: day(of: request))
    }

    private func slot(of notification: PlannedNotification) -> Slot {
        Slot(key: notification.key, day: notification.day.isoString)
    }

    private func matches(_ request: UNNotificationRequest, _ plan: OverdueRepeat) -> Bool {
        guard let trigger = request.trigger as? UNTimeIntervalNotificationTrigger, trigger.repeats else { return false }
        return trigger.timeInterval == plan.interval && slot(of: request) == slot(of: plan.original)
            && request.content.categoryIdentifier == categoryIdentifier(for: plan.original)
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
        if let repeating = await center.pendingRequests().first(where: { $0.trigger?.repeats == true && slot(of: $0) == slot(of: original) }) {
            // Keep the same delivered identifier while putting the silent card back, then re-arm its pending request.
            let silent = UNNotificationRequest(identifier: repeating.identifier, content: silentCopy(of: original), trigger: nil)
            if (try? await center.add(silent)) != nil { try? await center.add(repeating) }
            return
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: rules.restoreDelaySeconds, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: NotificationIdentifier.restored(original.identifier),
                                                    content: silentCopy(of: original), trigger: trigger))
    }

    private func silentCopy(of request: UNNotificationRequest) -> UNMutableNotificationContent {
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        content.sound = nil
        return content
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

    private func request(for notification: PlannedNotification, id: String) -> UNNotificationRequest {
        let content = content(for: notification)
        let trigger = UNCalendarNotificationTrigger(dateMatching: NotificationTrigger.components(for: notification, calendar: calendar.current),
                                                    repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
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
        case .event: notification.isRecurringEvent ? NotificationPayload.recurringEventCategory : NotificationPayload.eventCategory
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
            NotificationPayload.occurrenceDayKey: (notification.occurrenceDay ?? notification.day).isoString,
            NotificationPayload.reminderKey: notification.reminderID ?? "",
            NotificationPayload.eventKey: notification.eventID ?? "",
            NotificationPayload.eventStartKey: notification.start?.timeIntervalSince1970 ?? 0,
            NotificationPayload.keyKey: notification.key,
        ]
        return content
    }
}
