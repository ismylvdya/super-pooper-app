import Foundation
import Observation

/// The text of the notes open on their pages: read when the page opens, written shortly after typing stops and when
/// the page closes. The writes of one note run one after another, and the page reads the text again only after them.
@MainActor
@Observable
final class NoteTextEditor {
    private(set) var bodies: [String: NoteBody] = [:]
    @ObservationIgnored private let tasks: TaskState
    @ObservationIgnored private let store: TaskStore
    @ObservationIgnored private let appEvents: AppEventSink
    @ObservationIgnored private let delay: Delay
    @ObservationIgnored private let saveDelay: Double
    /// The write of each note's text waiting for typing to stop, and the writes running.
    @ObservationIgnored private var debounce: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var opening: [String: UUID] = [:]
    @ObservationIgnored private var failedDrafts: [String: NoteBody] = [:]
    private var saves: [String: Save] = [:]

    private struct Save {
        let id: UUID
        let text: String
        let isWriting: Bool
        let task: Task<String?, Never>
    }

    init(tasks: TaskState, store: TaskStore, appEvents: AppEventSink, delay: Delay, saveDelay: Double) {
        self.tasks = tasks
        self.store = store
        self.appEvents = appEvents
        self.delay = delay
        self.saveDelay = saveDelay
    }

    func open(_ name: String) async {
        guard bodies[name]?.state != .editing, opening[name] == nil else { return }
        let request = UUID()
        opening[name] = request
        defer { if opening[name] == request { opening[name] = nil } }

        _ = await saves[name]?.task.value
        guard opening[name] == request else { return }
        if let draft = failedDrafts.removeValue(forKey: name) {
            bodies[name] = draft
            return
        }
        bodies[name] = .loading
        guard let task = tasks.task(named: name) else {
            bodies[name] = .unavailable
            return
        }
        do {
            let text = try await store.text(of: task)
            if opening[name] == request { bodies[name] = .read(text) }
        } catch {
            guard opening[name] == request else { return }
            SyncLog.logger.error("text of \(name, privacy: .public) unreadable: \(String(describing: error), privacy: .public)")
            bodies[name] = .unavailable
        }
    }

    /// Ignored until the text was read: nothing typed into an unread text is ever written.
    func edit(_ text: String, of name: String) {
        guard var body = bodies[name], body.edit(text) else { return }
        bodies[name] = body
        debounce[name]?.cancel()
        debounce[name] = Task {
            try? await delay.wait(saveDelay)
            guard !Task.isCancelled else { return }
            _ = await save(name)?.value
        }
    }

    func hasPendingChanges(in name: String) -> Bool {
        bodies[name]?.hasUnsavedChanges == true || saves[name]?.isWriting == true
    }

    /// The page closes: what was typed and not written yet is written now.
    func close(_ name: String) {
        opening[name] = nil
        debounce.removeValue(forKey: name)?.cancel()
        save(name)
        bodies[name] = nil
    }

    /// What was typed a moment ago is written before the note is renamed.
    @discardableResult
    func flush(_ name: String) async -> Bool {
        debounce.removeValue(forKey: name)?.cancel()
        guard let pending = save(name) ?? saves[name]?.task else { return true }
        return await pending.value != nil
    }

    func finish(_ name: String) async {
        debounce.removeValue(forKey: name)?.cancel()
        if await save(name, confirming: true)?.value != nil {
            appEvents.send(.descriptionSaved(name))
        }
    }

    /// Every text typed and not written yet, written now (the app leaves the screen).
    func flushAll() async {
        let edited = bodies.filter { $0.value.hasUnsavedChanges }.keys
        for name in Set(edited).union(saves.keys) { await flush(name) }
    }

    /// Returns when the text typed into the note so far is written (after the pause).
    func waitForTyping(in name: String) async {
        await debounce[name]?.value
    }

    /// A text that could not be read is tried again after every sync (pull to refresh on its page).
    func reopenUnavailable() async {
        for (name, body) in bodies where body.state == .unavailable {
            await open(name)
        }
    }

    @discardableResult
    private func save(_ name: String, confirming: Bool = false) -> Task<String?, Never>? {
        guard let body = bodies[name] ?? failedDrafts[name], body.state == .editing else { return nil }
        let text = body.text
        let previous = saves[name]
        if let previous, previous.text == text { return previous.task }
        guard confirming || body.hasUnsavedChanges || previous != nil else { return nil }
        let id = UUID()
        let save = Task<String?, Never> {
            let previousResult = await previous?.task.value
            defer { if saves[name]?.id == id { saves[name] = nil } }
            let saved = previousResult ?? body.saved
            let base = previousResult == nil ? body.saved : previous?.text ?? body.saved
            if text == saved {
                let current = confirming ? await persist(nil, basedOn: saved, of: name) : saved
                if let current {
                    failedDrafts[name] = nil
                    bodies[name]?.markSaved(current, replacing: text)
                }
                return current
            }
            guard let proposed = MarkdownMerge.combine(base: base, saved, text) else {
                appEvents.send(.failure(.concurrentEdit(name)))
                if bodies[name] == nil { failedDrafts[name] = body }
                return nil
            }
            guard let written = await persist(proposed, basedOn: saved, of: name) else {
                if bodies[name] == nil { failedDrafts[name] = body }
                return nil
            }
            failedDrafts[name] = nil
            bodies[name]?.markSaved(written, replacing: text)
            return written
        }
        saves[name] = Save(id: id, text: text, isWriting: body.hasUnsavedChanges || previous?.isWriting == true, task: save)
        return save
    }

    /// Finishing an unchanged description still checks the vault without replacing any edits made in Obsidian.
    private func persist(_ text: String?, basedOn original: String, of name: String) async -> String? {
        guard let task = tasks.task(named: name) else { return nil }
        do {
            if let text {
                let result = try await store.setText(text, of: task, basedOn: original)
                let saved = result.savedText ?? text
                tasks.setDescriptionPresence(!saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, for: task.id)
                return saved
            }
            return try await store.text(of: task)
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return nil
        }
    }
}
