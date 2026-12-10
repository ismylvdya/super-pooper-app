import Foundation

/// Notes with conflicting versions (iCloud), where the store keeps them: every version, and keeping the one the user
/// picked.
@MainActor
final class ConflictResolver {
    private let versions: VersionConflictResolving?
    private let tasks: TaskState
    private let store: TaskStore
    private let derived: DerivedStatePublisher
    private let appEvents: AppEventSink

    init(versions: VersionConflictResolving?, tasks: TaskState, store: TaskStore,
         derived: DerivedStatePublisher, appEvents: AppEventSink) {
        self.versions = versions
        self.tasks = tasks
        self.store = store
        self.derived = derived
        self.appEvents = appEvents
    }

    /// Every version of a note in conflict, the current file first.
    func versions(of name: String) async -> [NoteVersion] {
        guard let versions else { return [] }
        do {
            return try await versions.versions(of: name)
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return []
        }
    }

    func resolve(_ text: String, of name: String, basedOn reviewed: [NoteVersion]) async -> Bool {
        guard let versions else { return false }
        do {
            try await versions.resolve(name, text: text, basedOn: reviewed)
            appEvents.send(.conflictResolved(name))
            await tasks.reload(from: store)
            await derived.publish()
            return true
        } catch {
            appEvents.send(.failure(AppFailure(error)))
            return false
        }
    }
}
