import Foundation

extension TaskFileStore {
    func updateVaultIndex(in document: inout TaskDocument, root: URL) {
        guard !document.prelude.contains("%% SuperPooper index: manual %%") else { return }
        let start = "%% SuperPooper index %%"
        let end = "%% End SuperPooper index %%"
        if let first = document.prelude.firstIndex(of: start),
           let last = document.prelude[first...].firstIndex(of: end) {
            document.prelude.removeSubrange(first...last)
        }

        let expected = [fileURL(root: root), doneURL(root: root), trashURL(root: root),
                        root.appendingPathComponent(rules.vault.settingsFile)]
        let files = ((try? fileSystem.listFiles(in: root)) ?? []).compactMap { url -> URL? in
            if let name = ICloudPlaceholder.realName(of: url.lastPathComponent) {
                return url.deletingLastPathComponent().appendingPathComponent(name)
            }
            return url.lastPathComponent.hasPrefix(".") || url.pathExtension.isEmpty ? nil : url
        }
        let prefix = VaultPaths.obsidianPlace(of: root, vaultsFolder: obsidian.vaultsFolder)?.pathPrefix
            ?? vaultSettings().obsidianPathPrefix
        var tree = VaultIndex()
        for url in files + expected {
            let relative = VaultPaths.relative(url, to: root)
            tree.insert(relative.split(separator: "/")[...])
        }
        let lines = tree.lines(path: prefix.split(separator: "/").map(String.init))
        let index = [start, root.lastPathComponent + "  "] + lines + [end]
        document.prelude.insert(contentsOf: index, at: 0)
    }
}

private struct VaultIndex {
    var children: [String: VaultIndex] = [:]

    mutating func insert(_ parts: ArraySlice<Substring>) {
        guard let name = parts.first else { return }
        children[String(name), default: VaultIndex()].insert(parts.dropFirst())
    }

    func lines(path: [String], indent: String = "") -> [String] {
        let names = children.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return names.enumerated().flatMap { index, name -> [String] in
            guard let node = children[name] else { return [] }
            let last = index == names.count - 1
            let branch = indent + (last ? "└── " : "├── ")
            let target = path + [name]
            if node.children.isEmpty {
                return [branch + "[[" + target.joined(separator: "/") + "|" + name + "]]  "]
            }
            return [branch + name + "/  "] + node.lines(path: target, indent: indent + (last ? "    " : "│   "))
        }
    }
}
