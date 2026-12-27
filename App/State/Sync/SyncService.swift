import Foundation
import Observation
import os

/// The full sync and what a change of the settings or of the time brings: the tasks read again, the vault's settings
/// note, auto-promotion, done tasks filed away, the calendars and reminders, then the widgets and the notifications.
@MainActor
@Observable
final class SyncService: SettingsObserver {
    private(set) var hasLoaded = false
    private(set) var isSyncing = false
    private(set) var successfulSyncs = 0
    @ObservationIgnored private var titleSaves: [UUID: () async -> Void] = [:]
    @ObservationIgnored private let config: AppConfig
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let tasks: TaskState
    @ObservationIgnored private let settings: SettingsController
    @ObservationIgnored private let day: DayStateController
    @ObservationIgnored private let sources: SourcesController
    @ObservationIgnored private let writer: NoteWriter
    @ObservationIgnored private let texts: NoteTextEditor
    @ObservationIgnored private let derived: DerivedStatePublisher
    @ObservationIgnored private let backups: BackupPolicy
    @ObservationIgnored private let appEvents: AppEventSink
    @ObservationIgnored private let dayCommands: DayCommands
    @ObservationIgnored private var running: Task<Void, Never>?
    /// Another sync was asked for while one runs.
    @ObservationIgnored private var again = false

    init(config: AppConfig, services: AppServices, tasks: TaskState, settings: SettingsController, day: DayStateController,
         sources: SourcesController, writer: NoteWriter, texts: NoteTextEditor, derived: DerivedStatePublisher,
         backups: BackupPolicy, appEvents: AppEventSink, dayCommands: DayCommands) {
        self.config = config
        self.services = services
        self.tasks = tasks
        self.settings = settings
        self.day = day
        self.sources = sources
        self.writer = writer
        self.texts = texts
        self.derived = derived
        self.backups = backups
        self.appEvents = appEvents
        self.dayCommands = dayCommands
    }

    /// Another sync waits for the running one.
    var isSyncQueued: Bool { again }

    /// A vault folder is chosen (it may still be loading).
    var hasVault: Bool { services.vault.hasVault }
    var vaultName: String? { services.vault.displayName }

    /// A call during sync waits for the running sync and one pass over the updated vault and settings.
    func sync() async {
        if let running {
            again = true
            await running.value
            return
        }
        let task = Task {
            isSyncing = true
            defer { isSyncing = false }
            repeat {
                again = false
                await performSync()
            } while again
        }
        running = task
        await task.value
        running = nil
    }

    func setTitleSave(_ id: UUID, save: (() async -> Void)?) {
        titleSaves[id] = save
    }

    func ensureLoaded() async {
        if !hasLoaded { await sync() }
    }

    var canSimulateDayTurn: Bool {
        !isSyncing && hasVault && tasks.vaultState == .ready && tasks.fileProblems.isEmpty
            && config.rules.day.earlyDayTurnTarget(in: day.context()) != nil
    }

    /// Advance the logical day, then read and publish it through the same sync as the automatic turn.
    func simulateDayTurn() async {
        guard running == nil, canSimulateDayTurn,
              let target = config.rules.day.earlyDayTurnTarget(in: day.context()) else { return }
        do {
            try day.startEarlyTurn(to: target)
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return
        }
        await sync()
        if tasks.vaultState == .ready && tasks.fileProblems.isEmpty {
            appEvents.send(.dayTurnSimulated)
        } else {
            appEvents.send(.dayTurnPending)
        }
    }

    /// While the app stays open over the end of the logical day, the new day is read and published right then: the day
    /// that is over takes its notifications with it, the widgets turn the page.
    func syncWhenTheDayEnds() async {
        let wait = day.context().dayEnd.timeIntervalSince(day.clock.now)
        guard wait > 0 else { return }
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled else { return }
        await sync()
    }

    /// The phone moved to another time zone or its clock jumped: the day is worked out again in the calendar as it is
    /// now, and the widgets and the notifications follow (a full sync, as at launch).
    func timeDidChange() async {
        day.refreshCalendar()
        await sync()
    }

    func selectVault(_ url: URL) async {
        SyncLog.logger.info("vault selected: \(url.path, privacy: .public)")
        do {
            try services.vault.select(url)
            await sync()
            if tasks.chosenFolder.isWholeVault { appEvents.send(.wholeVaultChosen) }
        } catch {
            SyncLog.logger.error("vault selection failed: \(String(describing: error), privacy: .public)")
            appEvents.send(.failure(AppFailure(error)))
        }
    }

    /// Other calendars or lists are read again, another folder synced; the notifications and the widget snapshot are
    /// planned again only when the change moves the day or what is in it. Anything else only changes how things look,
    /// and the widgets read that from the settings themselves.
    func settingsDidChange(from old: AppSettings) async {
        let new = settings.settings
        if old.notifications.snoozeMinutes != new.notifications.snoozeMinutes {
            services.notifications.registerCategories(config.actions, habitActionsEnabled: config.flags.habitNotificationActions,
                                                     snoozeTitle: L10n.snoozeTitle(minutes: new.notifications.snoozeMinutes))
        }
        if old.sources != new.sources { await sources.refresh() }
        if old.vault != new.vault { await sync() }
        day.rollDayIfNeeded()
        if new.replansDay(comparedTo: old) {
            await derived.publish()
        } else {
            derived.reloadWidgets()
        }
    }

    private func performSync() async {
        await texts.flushAll()
        for save in Array(titleSaves.values) { await save() }
        // The scan and the calendars read the folder and the lists from the settings file.
        settings.writeWaiting()
        day.rollDayIfNeeded()

        var conflicts: [String] = []
        var promoted: [String] = []
        var scanFailed = false
        let started = Date()
        if services.vault.hasVault {
            tasks.beginTrackingWrites()
            defer { tasks.endTrackingWrites() }
            do {
                let result = try await services.tasks.load()
                SyncLog.logger.info("vault scan: \(result.tasks.count) tasks in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
                tasks.setScanResult(result)
                if let problem = result.fileProblems.first {
                    appEvents.send(.failure(.vaultFile(problem)))
                    scanFailed = true
                }
                if let folder = services.folder { tasks.setChosenFolder(await folder.chosenFolder()) }
                if !scanFailed {
                    await takeInChangedLook()
                    do {
                        try await settings.syncWithVaultNote()
                    } catch {
                        appEvents.send(.failure(AppFailure(error)))
                    }
                    conflicts = result.conflicted
                    if conflicts.isEmpty {
                        if config.flags.autoPromote { promoted = await autoPromote() }
                        await writer.fileAwayDoneTasks()
                    }
                }
            } catch {
                let failure = AppFailure(error)
                tasks.setVaultState(.failed(failure))
                appEvents.send(.failure(failure))
                scanFailed = true
            }
        } else {
            tasks.setVaultState(.notSelected)
        }
        await sources.refresh()
        SyncLog.logger.info("sources ready after \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")

        hasLoaded = true
        // A vault that could not be read this time leaves the notifications and the widgets as they were.
        if !scanFailed { await derived.publish(refreshMirror: true) }
        let problems = derived.problemCount
        if !conflicts.isEmpty { appEvents.send(.conflictsFound(conflicts)) }
        if !promoted.isEmpty { appEvents.send(.promoted(promoted)) }
        if day.announceProblems(problems), config.flags.problemBadge { appEvents.send(.problemsFound(problems)) }
        await texts.reopenUnavailable()
        if services.vault.hasVault, !scanFailed, conflicts.isEmpty { successfulSyncs += 1 }
    }

    /// Today's sections and order as another device or a hand left them in the file (what iCloud kept, when two disagreed).
    private func takeInChangedLook() async {
        guard let mirroring = services.mirroring else {
            dayCommands.takeSectionTags()
            return
        }
        // The file is the truth of a habit's time today: its line wins over what this device remembers.
        if let current = await mirroring.currentLook() {
            dayCommands.takeSectionTags(headings: current.poolHeadings)
            dayCommands.takeTimes(of: current)
        }
        guard let look = await mirroring.changedLook() else { return }
        dayCommands.applyLook(look)
        await mirroring.accept(look)
    }

    /// Decided on the day's view (times on the phone's clock), written to the notes as they are.
    private func autoPromote() async -> [String] {
        let statuses = Set(config.rules.day.autoPromoteFrom.map(\.status))
        let candidates = AutoPromoter(promotableStatuses: statuses).candidates(in: day.local(tasks.tasks), context: day.context())
            .compactMap { tasks.task(named: $0.name) }
        guard !candidates.isEmpty else { return [] }
        try? await backups.backup(candidates, reason: "auto-promote")
        var promoted: [String] = []
        let marking = TaskMarking(today: day.context().today)
        for task in candidates {
            guard let result = try? await services.tasks.apply(marking.changes(setting: .thisWeek, on: task), to: task) else { continue }
            tasks.replace(result.task)
            promoted.append(task.name)
        }
        return promoted
    }
}
