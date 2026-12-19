import Foundation

/// File contents with the modification date seen at read time.
struct NoteFile: Sendable {
    let text: String
    let modificationDate: Date?
}

struct NoteFileChange: Sendable {
    let before: String?
    let after: String
}

enum NoteWriteError: Error, Equatable, Sendable {
    case notUTF8
    case notConfirmed(String)
}

/// File operations on notes and the app's own copies of them, coordinated with other writers (iCloud, Obsidian).
/// Nothing in the data layer touches files except through this.
protocol NoteFileSystem: Sendable {
    func listFiles(in folder: URL) throws -> [URL]
    /// The files and folders right inside `folder`.
    func contents(of folder: URL) throws -> [URL]
    func createFolder(_ url: URL) throws
    func read(_ url: URL) throws -> NoteFile
    func modificationDate(of url: URL) -> Date?
    func write(_ text: String, to url: URL) throws
    @discardableResult
    func update(_ urls: [URL], transform: @escaping @Sendable ([String?], [URL]) throws -> [String?]) async throws -> [URL: NoteFileChange]
    func move(_ url: URL, to destination: URL) throws
    func copy(_ url: URL, to destination: URL) throws
    func fileExists(_ url: URL) -> Bool
    /// Deletes a file or folder for good: a note from the trash screen after the user confirms, a backup past the kept
    /// number.
    func remove(_ url: URL) throws
}

extension NoteFileSystem {
    /// What was written is read back before the change counts as made (and before the app says it is).
    func isWritten(_ text: String, at url: URL) -> Bool {
        (try? read(url).text) == text
    }

    /// A move counts once the note is at its new place and gone from the old one (a rename that only changes
    /// letter case keeps the same file).
    func isMoved(_ source: URL, to target: URL) -> Bool {
        let samePlace = source.standardizedFileURL.path.lowercased() == target.standardizedFileURL.path.lowercased()
        return fileExists(target) && (samePlace || !fileExists(source))
    }
}

/// `NSFileCoordinator`-based implementation with atomic writes.
struct CoordinatedFileSystem: NoteFileSystem {
    /// Only the cheap `isRegularFile` key: iCloud attributes are slow to fetch and are asked
    /// for only when the folder is in iCloud Drive. Hidden folders inside (the trash, `.obsidian`) are skipped;
    /// hidden files stay, since iCloud keeps not-yet-downloaded notes as `.Name.md.icloud`.
    func listFiles(in folder: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, url.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
            } else if values?.isRegularFile == true {
                files.append(url)
            }
        }
        return files
    }

    func contents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    func createFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func read(_ url: URL) throws -> NoteFile {
        var result: Result<NoteFile, Error> = .failure(CocoaError(.fileReadUnknown))
        try coordinate { coordinator, errorPointer in
            coordinator.coordinate(readingItemAt: url, options: [], error: errorPointer) { readURL in
                result = Result {
                    let data = try Data(contentsOf: readURL)
                    guard let text = String(data: data, encoding: .utf8) else { throw NoteWriteError.notUTF8 }
                    return NoteFile(text: text, modificationDate: modificationDate(of: readURL))
                }
            }
        }
        return try result.get()
    }

    /// Always read from disk: a URL caches resource values, and a stale date would make the app's
    /// own previous write look like an edit made elsewhere.
    func modificationDate(of url: URL) -> Date? {
        var url = url
        url.removeCachedResourceValue(forKey: .contentModificationDateKey)
        return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func write(_ text: String, to url: URL) throws {
        var result: Result<Void, Error> = .success(())
        try coordinate { coordinator, errorPointer in
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: errorPointer) { writeURL in
                result = Result { try Data(text.utf8).write(to: writeURL, options: .atomic) }
            }
        }
        try result.get()
    }

    @discardableResult
    func update(_ urls: [URL], transform: @escaping @Sendable ([String?], [URL]) throws -> [String?]) async throws -> [URL: NoteFileChange] {
        guard !urls.isEmpty else { return [:] }
        let intents = urls.map { NSFileAccessIntent.writingIntent(with: $0, options: []) }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[URL: NoteFileChange], Error>) in
            coordinator.coordinate(with: intents, queue: OperationQueue()) { error in
                let result = Result {
                    if let error { throw error }
                    let targets = intents.map(\.url)
                    let before = try targets.map { url -> String? in
                        do { return try String(contentsOf: url, encoding: .utf8) }
                        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
                    }
                    let after = try transform(before, targets)
                    var changes: [URL: NoteFileChange] = [:]
                    for (index, text) in after.enumerated() {
                        guard let text, text != before[index] else { continue }
                        let url = targets[index]
                        try Data(text.utf8).write(to: url, options: .atomic)
                        guard try String(contentsOf: url, encoding: .utf8) == text else {
                            throw NoteWriteError.notConfirmed(url.lastPathComponent)
                        }
                        changes[urls[index]] = NoteFileChange(before: before[index], after: text)
                    }
                    return changes
                }
                continuation.resume(with: result)
            }
        }
    }

    func move(_ url: URL, to destination: URL) throws {
        var result: Result<Void, Error> = .success(())
        try coordinate { coordinator, errorPointer in
            coordinator.coordinate(writingItemAt: url, options: .forMoving, writingItemAt: destination,
                                   options: .forReplacing, error: errorPointer) { source, target in
                result = Result {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: source, to: target)
                }
            }
        }
        try result.get()
    }

    func copy(_ url: URL, to destination: URL) throws {
        var result: Result<Void, Error> = .success(())
        try coordinate { coordinator, errorPointer in
            coordinator.coordinate(readingItemAt: url, options: [], error: errorPointer) { source in
                result = Result {
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: destination)
                }
            }
        }
        try result.get()
    }

    func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func remove(_ url: URL) throws {
        var result: Result<Void, Error> = .success(())
        try coordinate { coordinator, errorPointer in
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: errorPointer) { target in
                result = Result { try FileManager.default.removeItem(at: target) }
            }
        }
        try result.get()
    }

    private func coordinate(_ body: (NSFileCoordinator, NSErrorPointer) -> Void) throws {
        var error: NSError?
        body(NSFileCoordinator(filePresenter: nil), &error)
        if let error { throw error }
    }
}
