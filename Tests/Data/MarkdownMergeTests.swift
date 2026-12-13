import Foundation
import Testing
@testable import SuperPooperApp

struct MarkdownMergeTests {
    @Test func bothEditorsKeepTheirIndependentChanges() {
        let base = "## Next actions\n- [ ] A\n- [ ] B\n## Someday\n"
        let mac = "## Next actions\n- [ ] A\n- [ ] B\n- [ ] From Obsidian\n## Someday\n"
        let phone = "## Next actions\n- [x] A\n- [ ] B\n## Someday\n"
        let expected = "## Next actions\n- [x] A\n- [ ] B\n- [ ] From Obsidian\n## Someday\n"
        #expect(MarkdownMerge.combine(base: base, mac, phone) == expected)
        #expect(MarkdownMerge.combine(base: base, phone, mac) == expected)
    }

    @Test func aLineEditedOnBothDevicesNeedsReview() {
        let base = "## Next actions\n- [ ] A\n"
        #expect(MarkdownMerge.combine(base: base, "## Next actions\n- [ ] Mac\n", "## Next actions\n- [ ] iPhone\n") == nil)
    }

    @Test func sourceFormattingDoesNotConflictWithTheEditItWasParsedFrom() {
        let first = "- [ ] A 📅 2026-10-22 ⚠️"
        let before = first + "\n- [ ] B 📅 2026-10-22 ⚠️\n"
        let source = "- [ ] A ⚠️ 📅 2026-10-22\n- [ ] B ⚠️ 📅 2026-10-22\n"
        let after = first + "\n    Description\n- [ ] B 📅 2026-10-22 ⚠️\n"

        #expect(MarkdownMerge.combine(base: before, source, after) == nil)
        let projected = MarkdownMerge.apply(after, to: source, parsed: before)
        #expect(projected == "- [ ] A ⚠️ 📅 2026-10-22\n    Description\n- [ ] B ⚠️ 📅 2026-10-22\n")

        let external = source.replacingOccurrences(of: "- [ ] A", with: "- [ ] A renamed")
        #expect(MarkdownMerge.combine(base: source, external, projected) == nil)
    }

    @Test func fileCoordinationUsesBytesWrittenAfterTheInitialRead() async throws {
        let fileSystem = CoordinatedFileSystem()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileSystem.createFolder(directory)
        let url = directory.appendingPathComponent("Tasks.md")
        let editor = "- [ ] A\n- [ ] From Obsidian\n"
        let base = "- [ ] A\n"
        try fileSystem.write(base, to: url)
        try fileSystem.write(editor, to: url)

        try await fileSystem.update([url]) { latest, _ in
            [latest[0].flatMap { MarkdownMerge.combine(base: base, $0, "- [x] A\n") }]
        }

        #expect(try fileSystem.read(url).text == "- [x] A\n- [ ] From Obsidian\n")
    }
}
