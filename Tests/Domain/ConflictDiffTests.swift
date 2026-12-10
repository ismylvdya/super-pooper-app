import Testing
@testable import SuperPooperApp

struct ConflictDiffTests {
    @Test func multipleVersionsStayAlignedAgainstTheCurrentFile() {
        let diff = ConflictDiff(texts: ["First\nOld\nLast\n", "First\nNew\nExtra\nLast\n", "First\nLast\n"])
        #expect(diff.rows.map { $0.lines.map { $0?.text } } == [
            ["First", "First", "First"], ["Old", "New", nil], [nil, "Extra", nil], ["Last", "Last", "Last"]
        ])
        #expect(diff.rows[1].lines.map { $0?.change } == [.removed, .added, nil])
        #expect(diff.rows[3].lines.map { $0?.number } == [3, 4, 2])
    }

    @Test func contextOverlapsJoinIntoOneBlockAndLongGapsAreCollapsed() {
        let base = (1...18).map(String.init)
        var changed = base
        changed[4] = "A"
        changed[6] = "B"
        changed[14] = "C"
        let diff = ConflictDiff(texts: [base.joined(separator: "\n"), changed.joined(separator: "\n")], context: 1)
        #expect(diff.blocks.map(\.rows) == [0..<3, 3..<8, 8..<13, 13..<16, 16..<18])
        #expect(diff.blocks.map(\.isContext) == [true, false, true, false, true])
    }

    @Test func aMissingFileIsEmptyAndAnUnavailableCopyIsUnknown() {
        let noCurrent = ConflictDiff(texts: ["", "A\nB\n", nil])
        #expect(noCurrent.rows.map { $0.lines.map { $0?.change } } == [[nil, .added, nil], [nil, .added, nil]])
        #expect(noCurrent.rows.map { $0.lines[1]?.number } == [1, 2])

        let unavailable = ConflictDiff(texts: ["A\nB\n", nil])
        #expect(!unavailable.hasChanges)
        #expect(unavailable.rows.allSatisfy { $0.lines[0]?.change == .context })
    }

    @Test func identicalVersionsShowNoChangesAndFinalNewlineDifferencesRemainVisible() {
        let identical = ConflictDiff(texts: ["A\n", "A\n"])
        #expect(!identical.hasChanges)
        #expect(identical.blocks.isEmpty)
        let newline = ConflictDiff(texts: ["A", "A\n"])
        #expect(newline.hasChanges && newline.differsAtEndOfFile)
    }
}
