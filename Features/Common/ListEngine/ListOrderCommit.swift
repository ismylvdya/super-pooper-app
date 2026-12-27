import ListEngineChumbulev

/// The engine reports a changed order before it reports a changed parent for the same gesture.
/// Send the order by itself only when there is no nesting intent in that landing.
@MainActor
final class ListOrderCommit<Row: Identifiable & Hashable> {
    private var waiting: [ListSection<Row>]?
    private var job: Task<Void, Never>?

    func submit(_ sections: [ListSection<Row>], apply: @escaping @MainActor ([ListSection<Row>]) async -> Void) {
        job?.cancel()
        waiting = sections
        job = Task { @MainActor in
            guard !Task.isCancelled, let received = waiting else { return }
            waiting = nil
            job = nil
            await apply(received)
        }
    }

    func takeForNesting() -> [ListSection<Row>]? {
        job?.cancel()
        job = nil
        defer { waiting = nil }
        return waiting
    }
}
