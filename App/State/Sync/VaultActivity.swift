import Foundation
import Observation

@MainActor
@Observable
final class VaultActivity {
    private var operations = 0
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    var isActive: Bool { operations > 0 }

    func begin() async {
        operations += 1
        if operations > 1 { await withCheckedContinuation { waiting.append($0) } }
    }

    func finish() {
        operations -= 1
        if !waiting.isEmpty { waiting.removeFirst().resume() }
    }
}

struct TrackedVaultLocation: VaultLocating {
    let base: VaultLocating
    let activity: VaultActivity

    var hasVault: Bool { base.hasVault }
    var displayName: String? { base.displayName }

    func select(_ url: URL) throws { try base.select(url) }

    func withRoot<T>(_ body: (URL) async throws -> T) async throws -> T {
        await activity.begin()
        do {
            let result = try await base.withRoot(body)
            await activity.finish()
            return result
        } catch {
            await activity.finish()
            throw error
        }
    }
}
