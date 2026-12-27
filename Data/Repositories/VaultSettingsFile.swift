import Foundation

/// The app's shared settings (day boundary, timeline, routines, pool order …) in the chosen folder:
/// `super-pooper-app-settings.json`, so every device reads the same ones. Not to be confused with a habit's own settings
/// (`HabitFile`).
struct VaultSettingsFile: SettingsNoteRepository {
    let location: VaultLocating
    let fileSystem: NoteFileSystem
    let fileName: String

    func read() async throws -> Data? {
        try await location.withRoot { root in
            let url = try settingsURL(in: root)
            guard fileSystem.fileExists(url) else { return nil }
            let json = Data(try fileSystem.read(url).text.utf8)
            guard var object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
                throw TaskStoreError.brokenFrontmatter(fileName)
            }
            var changed = json.first != 10
            if var pool = object["pool"] as? [String: Any], pool.removeValue(forKey: "criteria") != nil {
                object["pool"] = pool
                changed = true
            }
            guard changed else { return json }
            let migrated = try JSONSerialization.data(withJSONObject: object)
            try write(migrated, to: url)
            return migrated
        }
    }

    /// Pretty-printed with sorted keys, so the file reads well and changes little between writes.
    func write(_ json: Data) async throws {
        try await location.withRoot { root in
            try write(json, to: settingsURL(in: root))
        }
    }

    private func settingsURL(in root: URL) throws -> URL {
        let placeholder = root.appendingPathComponent("." + fileName + ".icloud")
        guard !fileSystem.fileExists(placeholder) else { throw TaskStoreError.notDownloaded(fileName) }
        return root.appendingPathComponent(fileName)
    }

    private func write(_ json: Data, to url: URL) throws {
        let object = try JSONSerialization.jsonObject(with: json)
        let pretty = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let text = "\n" + String(decoding: pretty, as: UTF8.self) + "\n"
        try fileSystem.write(text, to: url)
        guard fileSystem.isWritten(text, at: url) else { throw TaskStoreError.notConfirmed(fileName) }
    }
}
