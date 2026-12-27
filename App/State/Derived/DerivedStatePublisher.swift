import Foundation
@preconcurrency import UserNotifications

/// What follows every change of the data: the day plan, worked out once per change of its data and per minute (a screen
/// asks for it several times per drawing), the widget snapshot and reload, and the notification schedule, planned in
/// its own line (`NotificationQueue`).
@MainActor
final class DerivedStatePublisher {
    private let config: AppConfig
    private let tasks: TaskState
    private let day: DayStateController
    private let sections: DaySectionsController
    private let sources: SourcesController
    private let settings: SettingsController
    private let snapshotStore: SnapshotStore
    private let alertStateStore: AlertStateStore
    private let snoozeStore: SnoozeStore
    private let widgets: WidgetReloading
    private let notifications: NotificationScheduling
    private let alarms: AlarmScheduling
    private let mirroring: DayMirroring?
    private let appEvents: AppEventSink
    private let queue = NotificationQueue()
    private var lastMirror: DayMirror?
    /// Alarms stopped with their slider whose notification is still to be shown (key and day), right away by the next plan.
    private var stoppedAlarms: [NotificationSnooze] = []
    /// The last plan of each day asked for (0 = today), with what it was worked out from.
    private var plans: [Int: CachedPlan] = [:]

    init(config: AppConfig, tasks: TaskState, day: DayStateController, sections: DaySectionsController, sources: SourcesController,
         settings: SettingsController, services: AppServices, appEvents: AppEventSink) {
        self.config = config
        self.tasks = tasks
        self.day = day
        self.sections = sections
        self.sources = sources
        self.settings = settings
        snapshotStore = services.snapshotStore
        alertStateStore = services.alertStateStore
        snoozeStore = services.snoozeStore
        widgets = services.widgets
        notifications = services.notifications
        alarms = services.alarms
        mirroring = services.mirroring
        self.appEvents = appEvents
    }

    /// Today (`dayOffset` 0) or another day browsed on Today.
    func plan(at date: Date, dayOffset: Int = 0) -> DayPlan {
        let settings = settings.settings
        let context = day.context(at: date)
        let key = PlanKey(tasks: tasks.tasks, events: sources.events, reminders: sources.reminders, dayState: day.dayState,
                          sections: sections.snapshot(on: context.today.adding(days: dayOffset)), settings: settings,
                          calendar: day.calendar, eventsKnown: sources.eventsKnown, minute: PlanKey.minute(of: date))
        if let cached = plans[dayOffset], cached.key == key { return cached.plan }
        let plan = DayPlanning.plan(config: config, settings: settings, tasks: key.tasks, events: key.events, reminders: key.reminders,
                                    dayState: key.dayState, sections: key.sections, context: context, dayOffset: dayOffset,
                                    eventsKnown: key.eventsKnown)
        plans[dayOffset] = CachedPlan(key: key, plan: plan)
        return plan
    }

    var problemCount: Int { tasks.fileProblems.count + plan(at: day.clock.now).problems.count }

    /// The widget snapshot and reload, and the notification schedule. The notification center can be slow to answer
    /// (or not answer at all in a broken simulator); nothing waits for it here.
    func publish(refreshMirror: Bool = false) async {
        let context = day.context()
        if config.flags.widgetSnapshot {
            // The widget shows the next hours from this one snapshot, past the day boundary too.
            let rules = config.rules.widgets
            let reach = context.dayEnd.addingTimeInterval(Double(rules.entryCount * rules.refreshMinutes) * 60)
            let snapshot = WidgetSnapshot(generatedAt: context.now, tasks: tasks.tasks, events: sources.events,
                                          reminders: sources.reminders.filter { $0.due >= context.dayStart && $0.due < reach },
                                          dayState: day.dayState, eventsKnown: sources.eventsKnown)
            try? snapshotStore.save(snapshot)
        }
        widgets.reloadAll()
        queue.schedulePlan { [weak self] in await self?.reschedule(context: context) }
        await mirrorToday(force: refreshMirror)
    }

    /// The store's file looks as today does (`DayMirroring`).
    private func mirrorToday(force: Bool) async {
        guard let mirroring else { return }
        let plan = plan(at: day.clock.now)
        let definitions = sections.definitions
        let titles = Dictionary(definitions.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let items = Dictionary(plan.sections.map { ($0.id, $0.items) }, uniquingKeysWith: { first, _ in first })
        let sections = sections.snapshot(on: day.context().today).order.map { section in
            DayMirror.Section(title: section.title ?? titles[section.id].map(L10n.string) ?? section.id,
                              names: items[section.id, default: []].filter { $0.depth == 0 }.map(\.id))
        }
        var timed: [String: LocalTime] = [:]
        for slot in plan.timeline {
            // An overdue block rides on the cursor: what the file says is its own time, not the moving one.
            if case .task(let item) = slot.content {
                timed[item.id] = slot.start > plan.now ? LocalTime(slot.start, in: day.calendar) : slot.time
            }
        }
        let mirror = DayMirror(sections: sections, timed: timed, skipped: day.skippedNames)
        guard force || mirror != lastMirror else { return }
        do {
            if let lines = try await mirroring.mirror(mirror) {
                lastMirror = mirror
                tasks.setNextLines(lines)
            }
        } catch VaultAccessError.notSelected {
            // No vault is expected during onboarding.
        } catch {
            appEvents.send(.failure(AppFailure(error)))
        }
    }

    /// Only how things look changed: the widgets read that from the settings themselves.
    func reloadWidgets() {
        widgets.reloadAll()
    }

    /// The notifications planned again now (a new picture), in line with the other plans; returns when it is done.
    func replanNotifications() async {
        let context = day.context()
        queue.schedulePlan { [weak self] in await self?.reschedule(context: context) }
        await queue.waitUntilIdle()
    }

    /// A notification swiped away or tapped comes back (silently) while its day lasts, in line with the plans: a plan
    /// being scheduled finishes first, and a plan made after it waits, so a sync never takes away the request just put back.
    func restore(_ request: UNNotificationRequest) async {
        let day = (request.content.userInfo[NotificationPayload.dayKey] as? String).flatMap(LocalDate.init(isoString:))
        guard !StaleNotifications.isOver(day, today: self.day.context().today) else { return }
        let notifications = notifications
        await queue.run { await notifications.restore(request) }
    }

    /// Notification actions only replan the alert. AlarmKit snooze reschedules its alarm through the existing timeline path.
    func snooze(key: String, day: LocalDate, shown identifier: String, minutes: Int, fromAlarm: Bool,
                writeTime: (String, Date) async -> Void) async {
        let context = self.day.context()
        guard !StaleNotifications.isOver(day, today: context.today) else { return }
        let until = context.now.addingTimeInterval(Double(minutes) * 60)
        let inputs = notificationInputs(context: context)
        let saved = currentSnoozes(in: context)
        let deferred = saved.first {
            $0.key == key && context.logicalDay(of: $0.until) == day
                && NotificationIdentifier.shown(identifier).hasPrefix(NotificationPayload.prefix + "snooze|")
        }
        guard let original = deferred?.alert ?? inputs.all().first(where: { $0.key == key && $0.day == day }) else { return }
        let task = original.taskName.flatMap { name in inputs.tasks.first { $0.name.isSameNoteName(as: name) } }
        if fromAlarm, let task, NotificationSnoozing.writesTime(original, until: until, context: context) {
            await writeTime(task.name, until)
        } else if fromAlarm, let task, let moves = NotificationSnoozing.moves(snoozing: original, of: task, until: until,
                                                                              today: inputs.todayTimes, context: context) {
            self.day.setTimeMoves(moves)
            widgets.reloadAll()
        } else {
            let snooze = NotificationSnooze(key: key, day: original.day, until: until, alert: fromAlarm ? nil : original)
            do {
                try snoozeStore.save(NotificationSnoozing.adding(snooze, to: saved, context: context))
            } catch {
                appEvents.send(.failure(AppFailure(error)))
                return
            }
        }
        let notifications = notifications
        await queue.run { await notifications.remove(shown: identifier) }
        await replanNotifications()
    }

    /// An alarm stopped with its slider (or the cross on its banner): its notification is shown right away, not at a
    /// moment ahead (a trigger keeps only minutes, so a moment seconds ahead is already past), under the snooze's own
    /// identifier, and stays in Notification Center while its item is open. The item is not touched.
    func alarmStopped(key: String, day: LocalDate) async {
        let context = self.day.context()
        guard !StaleNotifications.isOver(day, today: context.today) else { return }
        let snooze = NotificationSnooze(key: key, day: day, until: context.now)
        try? snoozeStore.save(NotificationSnoozing.adding(snooze, to: snoozeStore.load(), context: context))
        stoppedAlarms.append(snooze)
        await replanNotifications()
    }

    /// Asks for the system's permission for alarms; false when refused.
    func requestAlarmAccess() async -> Bool {
        await alarms.requestAccess()
    }

    /// A notification dismissed from its button leaves Notification Center; its item and the schedule stay as they are.
    func dismiss(shown identifier: String) async {
        let notifications = notifications
        await queue.run { await notifications.remove(shown: identifier) }
    }

    /// Background work waits for the notification schedule before the app is suspended.
    func waitForNotifications() async {
        await queue.waitUntilIdle()
    }

    /// How many notification jobs were put in line so far (tests watch a restore take its place).
    var notificationJobs: Int { queue.enqueued }

    private func reschedule(context: DayContext) async {
        let settings = settings.settings
        guard config.flags.notifications, settings.notifications.enabled else {
            await notifications.removeAll()
            await alarms.sync([])
            return
        }
        let inputs = notificationInputs(context: context)
        let alarmPlanner = AlarmPlanner(sounds: SystemAlarmSounds.all(config.rules.alarms), defaultSound: settings.notifications.alarmSound)
        // An alarm rings instead of its notification, when alarms may ring.
        let rings = alarms.isAuthorized
        let alarmed = rings ? alarmPlanner : nil
        let wanted = inputs.planner.plan(tasks: inputs.tasks, reminders: inputs.reminders, events: inputs.events,
                                         skipped: inputs.skipped, todayTimes: inputs.todayTimes, context: context)
        await alarms.sync(alarmed?.alarms(wanted, tasks: inputs.tasks) ?? [])
        let planned = alarmed?.withoutAlarmed(wanted, tasks: inputs.tasks) ?? wanted
        let stillValid = inputs.planner.stillValidToday(tasks: inputs.tasks, reminders: inputs.reminders, events: inputs.events,
                                                        skipped: inputs.skipped, todayTimes: inputs.todayTimes, context: context)
        let valid = alarmed?.withoutAlarmed(stillValid, tasks: inputs.tasks) ?? stillValid
        // Alerts moved into the past or added too late come right away, once.
        let all = alarmed?.withoutAlarmed(inputs.all(), tasks: inputs.tasks) ?? inputs.all()
        let previous = alertStateStore.load()
        let late = LateAlerts.due(all, pending: previous?.pending ?? [:], known: previous.map { Set($0.known) }, context: context)
        try? alertStateStore.save(AlertState(
            pending: Dictionary(planned.map { ($0.key, $0.fireDate) }, uniquingKeysWith: min),
            known: Array(Set(all.map(\.key)))))
        // A snooze may be an alarm's own, stopped with its slider: its item has no notification of its own otherwise.
        let savedSnoozes = currentSnoozes(in: context)
        let snoozed = NotificationSnoozing.notifications(savedSnoozes, valid: stillValid, context: context) { alert in
            switch alert.kind {
            case .task, .habit:
                return inputs.tasks.contains { $0.name.isSameNoteName(as: alert.taskName ?? "") && !$0.isArchived && !$0.isDone(on: alert.day) }
            case .reminder:
                return inputs.reminders.contains { $0.id == alert.reminderID && !$0.isCompleted }
            case .event:
                return true
            }
        }
        let muted = Set(savedSnoozes.filter { $0.alert != nil }.map { NotificationSnooze.Slot(key: $0.key, day: $0.day) })
        let unsnoozed = { (alert: PlannedNotification) in
            !muted.contains(NotificationSnooze.Slot(key: alert.key, day: alert.day))
        }
        let interval = settings.notifications.overdueRepeatMinutes
        let again = settings.notifications.repeatsOverdue
            ? OverdueRepeats.plan(valid.filter(unsnoozed), minutes: interval > 0 ? interval : config.defaultSettings.values.notifications.overdueRepeatMinutes,
                                  context: context)
            : []
        // A stopped alarm's notification is shown now, once; the snooze keeps it in Notification Center after that.
        let stopped = snoozed.filter { notification in stoppedAlarms.contains { $0.key == notification.key && $0.day == notification.day } }
        stoppedAlarms = []
        await notifications.sync(planned: planned.filter(unsnoozed) + snoozed.filter { $0.fireDate > context.now },
                                 stillValid: valid.filter(unsnoozed) + late.filter(unsnoozed) + snoozed, now: late.filter(unsnoozed) + stopped, overdue: again)
    }

    /// What the notifications are planned from now.
    private func notificationInputs(context: DayContext) -> NotificationInputs {
        let rules = config.rules.notifications
        let dayState = day.dayState
        let isToday = dayState.day == context.today
        // Skip today (habits) and Not today (tasks) both take an item out of today's notifications; blocks dragged or
        // snoozed today ring at their new time, or not at all from the pool. Times kept in a zone of their own ring at
        // the phone's time for that moment.
        return NotificationInputs(planner: NotificationPlanner(horizonDays: rules.horizonDays, limit: rules.limit),
                                  tasks: ZonedTimes.local(tasks.tasks, calendar: context.calendar, today: context.today),
                                  reminders: sources.reminders, events: sources.events,
                                  skipped: Set(isToday ? dayState.skipped : []),
                                  todayTimes: TodayTimes(isToday ? dayState.timeMoves : []), context: context)
    }

    /// The snoozes of today; those of days that are over are forgotten.
    private func currentSnoozes(in context: DayContext) -> [NotificationSnooze] {
        let stored = snoozeStore.load()
        let current = NotificationSnoozing.current(stored, context: context)
        if current.count != stored.count { try? snoozeStore.save(current) }
        return current
    }
}

/// The data one notification plan is made from.
private struct NotificationInputs {
    let planner: NotificationPlanner
    let tasks: [TaskItem]
    let reminders: [ReminderItem]
    let events: [CalendarEvent]
    let skipped: Set<String>
    let todayTimes: TodayTimes
    let context: DayContext

    /// Everything of today and the coming days, past times included.
    func all() -> [PlannedNotification] {
        planner.all(tasks: tasks, reminders: reminders, events: events, skipped: skipped, todayTimes: todayTimes, context: context)
    }
}
