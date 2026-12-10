import CryptoKit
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
    enum Contents: Hashable, Sendable {
        case text(String)
        case missing
        case unavailable
    }

    let id: String
    let isCurrent: Bool
    let modified: Date?
    let device: String?
    let contents: Contents

    var text: String? {
        guard case .text(let text) = contents else { return nil }
        return text
    }

    var comparisonText: String? { contents == .missing ? "" : text }

    static func canResolve(_ versions: [NoteVersion]) -> Bool {
        versions.count > 1 && versions.contains { $0.text != nil }
            && versions.allSatisfy { $0.contents != .unavailable }
    }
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
        let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
        guard !conflicts.isEmpty else { return [] }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let current = NSFileVersion.currentVersionOfItem(at: url)
        let mayBeMissing = current == nil && mayLackCurrentFile(at: url)
        let contents = coordinatedContents(of: url, with: coordinator, mayBeMissing: mayBeMissing)
        return snapshots(current: current, contents: contents, conflicts: conflicts, coordinator: coordinator)
    }

    func resolve(_ url: URL, text: String, basedOn versions: Set<NoteVersion>) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<Void, Error> = .failure(TaskStoreError.notConfirmed(url.lastPathComponent))
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error) { target in
            result = Result {
                let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []
                let current = NSFileVersion.currentVersionOfItem(at: target)
                let mayBeMissing = current == nil && mayLackCurrentFile(at: target)
                let contents = readContents(at: target, mayBeMissing: mayBeMissing)
                let actual = snapshots(current: current, contents: contents, conflicts: conflicts, coordinator: coordinator)
                guard !conflicts.isEmpty, NoteVersion.canResolve(actual), Set(actual) == versions else {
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

    private func snapshots(current: NSFileVersion?, contents: NoteVersion.Contents, conflicts: [NSFileVersion],
                           coordinator: NSFileCoordinator) -> [NoteVersion] {
        let currentCopy = NoteVersion(id: "current", isCurrent: true, modified: current?.modificationDate,
                                      device: current?.localizedNameOfSavingComputer, contents: contents)
        let alternatives = conflicts.map { version in
            // Foundation documents a nil URL when a version's storage was deleted, even though Swift imports it as nonoptional.
            let storage = version.value(forKey: "URL") as? URL
            let contents = storage.map { coordinatedContents(of: $0, with: coordinator) } ?? .unavailable
            let fingerprint = (try? NSKeyedArchiver.archivedData(withRootObject: version.persistentIdentifier, requiringSecureCoding: false))
                .map { SHA256.hash(data: $0).description } ?? storage?.absoluteString
            return NoteVersion(id: fingerprint ?? "unavailable", isCurrent: false, modified: version.modificationDate,
                               device: version.localizedNameOfSavingComputer, contents: fingerprint == nil ? .unavailable : contents)
        }
        return [currentCopy] + alternatives.sorted { ($0.modified ?? .distantPast, $0.id) > ($1.modified ?? .distantPast, $1.id) }
    }

    private func coordinatedContents(of url: URL, with coordinator: NSFileCoordinator,
                                     mayBeMissing: Bool = false) -> NoteVersion.Contents {
        var error: NSError?
        var result = NoteVersion.Contents.unavailable
        coordinator.coordinate(readingItemAt: url, options: [], error: &error) { target in
            result = readContents(at: target, mayBeMissing: mayBeMissing)
        }
        if mayBeMissing, isMissing(error) { return .missing }
        return error == nil ? result : .unavailable
    }

    private func readContents(at url: URL, mayBeMissing: Bool) -> NoteVersion.Contents {
        do {
            return .text(try String(contentsOf: url, encoding: .utf8))
        } catch {
            return mayBeMissing && isMissing(error as NSError) ? .missing : .unavailable
        }
    }

    private func isMissing(_ error: NSError?) -> Bool {
        guard let error, error.domain == NSCocoaErrorDomain else { return false }
        return error.code == CocoaError.fileNoSuchFile.rawValue || error.code == CocoaError.fileReadNoSuchFile.rawValue
    }

    private func mayLackCurrentFile(at url: URL) -> Bool {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        return isDownloaded(url) && !FileManager.default.fileExists(atPath: placeholder.path)
    }
}

/// Placeholder files of evicted items look like `.Name.md.icloud`.
enum ICloudPlaceholder {
    static func realName(of fileName: String) -> String? {
        guard fileName.hasPrefix("."), fileName.hasSuffix(".icloud") else { return nil }
        return String(fileName.dropFirst().dropLast(".icloud".count))
    }
}
