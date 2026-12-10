import Foundation

extension TaskFileStore: VersionConflictResolving {
    func conflictedFiles(root: URL, snapshot: Snapshot) -> [String] {
        let urls = Set(snapshot.source.keys).union([fileURL(root: root), doneURL(root: root), trashURL(root: root)])
        return urls.filter { ubiquity.hasConflicts($0) }.map(\.lastPathComponent).sorted()
    }

    func versions(of name: String) async throws -> [NoteVersion] {
        try await location.withRoot { root in
            let url = try conflictURL(name, root: root)
            guard ubiquity.hasConflicts(url) else { return [] }
            if !ubiquity.isDownloaded(url) { try? ubiquity.startDownloading(url) }
            return try ubiquity.versions(of: url)
        }
    }

    func resolve(_ name: String, text: String, basedOn versions: [NoteVersion]) async throws {
        try await location.withRoot { root in
            let url = try conflictURL(name, root: root)
            let reviewed = Set(versions)
            guard NoteVersion.canResolve(versions), reviewed.count > 1, Set(try ubiquity.versions(of: url)) == reviewed else {
                throw TaskStoreError.concurrentEdit(name)
            }
            if url.pathExtension == "json" {
                guard let file = try? JSONDecoder().decode(HabitFile.self, from: Data(text.utf8)),
                      file.id == url.deletingPathExtension().lastPathComponent else {
                    throw TaskStoreError.invalidResolution(name)
                }
            }
            try backups.backupVersions(versions, fileName: name)
            try ubiquity.resolve(url, text: text, basedOn: reviewed)
        }
    }

    private func conflictURL(_ name: String, root: URL) throws -> URL {
        let active = fileURL(root: root)
        let legacy = active.deletingLastPathComponent().appendingPathComponent(format.legacyFile)
        let files = [active, doneURL(root: root), trashURL(root: root), legacy]
        if let file = files.first(where: { $0.lastPathComponent == name }) { return file }
        guard name == (name as NSString).lastPathComponent, name.hasSuffix(".json") else {
            throw TaskStoreError.fileMissing(name)
        }
        return habitsFolder(root: root).appendingPathComponent(name)
    }
}
