import CryptoKit
import Foundation

/// Records name fingerprints for conflict recovery. The file stays local to this device.
struct PermanentDeletionMemory: Sendable {
    let store: JSONFileStore

    func names(matching names: Set<String>, in root: URL) -> Set<String> {
        let deleted = fingerprints(in: root)
        return names.filter { deleted.contains(fingerprint($0)) }
    }

    func record(_ names: [String], in root: URL) throws {
        let recorded = fingerprints(in: root).union(names.map(fingerprint))
        try store.write(recorded.sorted(), to: fileName(for: root))
    }

    private func fingerprints(in root: URL) -> Set<String> {
        Set(store.read([String].self, from: fileName(for: root)) ?? [])
    }

    private func fileName(for root: URL) -> String {
        "permanent-deletions-\(fingerprint(root.standardizedFileURL.path)).json"
    }

    private func fingerprint(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).description
    }
}
