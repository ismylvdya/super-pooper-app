import Testing
@testable import SuperPooperApp

struct ConflictDiffTests {
    @Test func multipleVersionsShowOnlyChangedRowsWithTheirOriginalNumbers() {
        let diff = ConflictDiff(texts: ["First\nOld\nLast\n", "First\nNew\nExtra\nLast\n", "First\nLast\n"])
        #expect(diff.rows.map { $0.lines.map { $0?.text } } == [["Old", "New", nil], [nil, "Extra", nil]])
        #expect(diff.rows[0].lines.map { $0?.change } == [.modified, .modified, nil])
        #expect(diff.rows[1].lines.map { $0?.change } == [nil, .added, nil])
        #expect(diff.rows.map { $0.lines.map { $0?.number } } == [[2, 2, nil], [nil, 3, nil]])
    }

    @Test func aLineOnlyInTheCurrentVersionIsGreenWithAnEmptyOppositeCell() {
        let diff = ConflictDiff(texts: ["First\nOnly on the left\nLast\n", "First\nLast\n"])
        #expect(diff.rows.count == 1)
        #expect(diff.rows.first?.lines.map { $0?.change } == [.added, nil])
    }

    @Test func aMissingFileIsEmptyAndAnUnavailableCopyIsUnknown() {
        let noCurrent = ConflictDiff(texts: ["", "A\nB\n", nil])
        #expect(noCurrent.rows.map { $0.lines.map { $0?.change } } == [[nil, .added, nil], [nil, .added, nil]])
        #expect(noCurrent.rows.map { $0.lines[1]?.number } == [1, 2])

        let unavailable = ConflictDiff(texts: ["A\nB\n", nil])
        #expect(!unavailable.hasChanges)
        #expect(unavailable.rows.isEmpty)
    }

    @Test func identicalVersionsShowNoChangesAndFinalNewlineDifferencesRemainVisible() {
        let identical = ConflictDiff(texts: ["A\n", "A\n"])
        #expect(!identical.hasChanges)
        #expect(identical.rows.isEmpty)
        let newline = ConflictDiff(texts: ["A", "A\n"])
        #expect(newline.hasChanges && newline.differsAtEndOfFile)
        #expect(newline.rows.isEmpty)
    }
}
