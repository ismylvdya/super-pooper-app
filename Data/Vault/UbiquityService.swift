import Foundation

/// iCloud Drive specifics behind a protocol, so tests can fake evicted files and conflicts.
protocol UbiquityService: Sendable {
    /// Whether the folder lives in iCloud Drive at all; local folders skip the (slow) iCloud checks.
    func isUbiquitous(_ folder: URL) -> Bool
    /// `false` while the file is only a cloud placeholder.
    func isDownloaded(_ url: URL) -> Bool
    func startDownloading(_ url: URL) throws
    func isCurrent(_ url: URL) -> Bool
    /// Whether iCloud holds conflicting versions of the file. The app never picks one by itself.
    func hasConflicts(_ url: URL) -> Bool
    /// The file as it is now plus every conflicting version, for the user to compare.
    func versions(of url: URL) throws -> [NoteVersion]
    func resolve(_ url: URL, text: String, basedOn versions: Set<NoteVersion>) throws
}

/// One version of a note in an iCloud conflict.
struct NoteVersion: Identifiable, Hashable, Sendable {
    let id: String
    /// The file as this device has it right now.
    let isCurrent: Bool
    let modified: Date?
    /// The device that saved it, when iCloud knows.
    let device: String?
    let text: String
}

extension UbiquityService {
    func isUbiquitous(_ folder: URL) -> Bool { true }
    func isCurrent(_ url: URL) -> Bool { isDownloaded(url) }
}

/// Real iCloud Drive behaviour.
struct ICloudUbiquityService: UbiquityService {
    /// The app's own container is never iCloud; asking the file provider about it can block (simulator).
    private func isInAppContainer(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path + "/")
    }

    func isUbiquitous(_ folder: URL) -> Bool {
        guard !isInAppContainer(folder) else { return false }
        return (try? folder.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }

    func isDownloaded(_ url: URL) -> Bool {
        let status = downloadStatus(of: url)
        return status == nil || status == .current || status == .downloaded
    }

    func isCurrent(_ url: URL) -> Bool {
        let status = downloadStatus(of: url)
        return status == nil || status == .current
    }

    private func downloadStatus(of url: URL) -> URLUbiquitousItemDownloadingStatus? {
        guard !isInAppContainer(url) else { return nil }
        var url = url
        url.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingStatusKey)
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true else { return nil }
        return values.ubiquitousItemDownloadingStatus ?? .notDownloaded
    }

    func startDownloading(_ url: URL) throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// Asking `NSFileVersion` is slow, so the cheap resource flag is checked first.
    func hasConflicts(_ url: URL) -> Bool {
        guard !isInAppContainer(url) else { return false }
        var url = url
        url.removeCachedResourceValue(forKey: .ubiquitousItemHasUnresolvedConflictsKey)
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemHasUnresolvedConflictsKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true else { return false }
        return values.ubiquitousItemHasUnresolvedConflicts == true
    }

    func versions(of url: URL) throws -> [NoteVersion] {
        try readVersions(at: url, conflicts: NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [])
    }

    func resolve(_ url: URL, text: String, basedOn versions: Set<NoteVersion>) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<Void, Error> = .failure(TaskStoreError.notConfirmed(url.lastPathComponent))
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error) { target in
            result = Result {
                let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []
                let actual = try readVersions(at: target, conflicts: conflicts)
                guard !conflicts.isEmpty, Set(actual) == versions else {
                    throw TaskStoreError.concurrentEdit(url.lastPathComponent)
                }
                if actual.first?.text != text {
                    try Data(text.utf8).write(to: target, options: .atomic)
                }
                guard try String(contentsOf: target, encoding: .utf8) == text else {
                    throw TaskStoreError.notConfirmed(url.lastPathComponent)
                }
                for version in conflicts { version.isResolved = true }
            }
        }
        if let error { throw error }
        try result.get()
    }

    private func readVersions(at url: URL, conflicts: [NSFileVersion]) throws -> [NoteVersion] {
        let current = NSFileVersion.currentVersionOfItem(at: url)
        return [NoteVersion(id: Self.currentID, isCurrent: true, modified: current?.modificationDate,
                            device: current?.localizedNameOfSavingComputer,
                            text: try String(contentsOf: url, encoding: .utf8))] + (try conflicts.map { version in
            NoteVersion(id: version.url.path, isCurrent: false, modified: version.modificationDate,
                        device: version.localizedNameOfSavingComputer,
                        text: try String(contentsOf: version.url, encoding: .utf8))
        })
    }

    private static let currentID = "current"
}

/// Placeholder files of evicted items look like `.Name.md.icloud`.
enum ICloudPlaceholder {
    static func realName(of fileName: String) -> String? {
        guard fileName.hasPrefix("."), fileName.hasSuffix(".icloud") else { return nil }
        return String(fileName.dropFirst().dropLast(".icloud".count))
    }
}
