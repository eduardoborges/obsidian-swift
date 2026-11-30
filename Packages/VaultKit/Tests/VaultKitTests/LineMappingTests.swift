import Foundation
import Testing
@testable import VaultKit

@Suite struct LineMappingTests {
    private let daily = "---\ntags:\n  - diario\n---\n## Tarefas\n- [ ] a\n\n## Registro\nx\n\n## Commits\ny\n"

    /// A property added in reading view puts a line in the frontmatter, and every fold under it moves down one.
    @Test func foldsMoveWithAPropertyAddedAboveThem() throws {
        let added = try #require(PropertyWriter.textEdit(for: .add("status"), in: daily))
        #expect(NoteLines.map([4, 7, 10], from: daily, to: TextEdit.applying([added], to: daily)) == [5, 8, 11])
        let item = try #require(PropertyWriter.textEdit(for: .addItem("tags", .string("x")), in: daily))
        #expect(NoteLines.map([4, 7, 10], from: daily, to: TextEdit.applying([item], to: daily)) == [5, 8, 11])
        let removed = try #require(PropertyWriter.textEdit(for: .remove("tags"), in: daily))
        #expect(NoteLines.map([4, 7, 10], from: daily, to: TextEdit.applying([removed], to: daily)) == [2, 5, 8])
    }

    /// Lines appended to a note on disk, as a sync or a journal hook does, leave the folds above where they were.
    @Test func linesAddedBelowLeaveTheFoldsAlone() {
        #expect(NoteLines.map([4, 7, 10], from: daily, to: daily + "- [ ] nova\n") == [4, 7, 10])
    }

    /// Going by characters, the `## ` the two headings share would keep the fold on the first line.
    @Test func aHeadingAddedRightAboveAFoldedOnePushesItDown() {
        #expect(NoteLines.map([0], from: "## A\nx\n", to: "## B\n## A\nx\n") == [1])
    }

    /// Checking a folded task's box changes its line but no line count, so the fold stays on it.
    @Test func anEditThatKeepsTheNumberOfLinesKeepsEveryLine() throws {
        let text = "- [ ] a\n\t- b\n- [ ] c\n\t- d\n"
        let checked = try #require(EditingRules.toggleTask(in: text, line: 0))
        #expect(NoteLines.map([0, 2], from: text, to: TextEdit.applying([checked], to: text)) == [0, 2])
    }

    @Test func linesAnEditReplacedWithMoreOrFewerAreDropped() {
        #expect(NoteLines.map([0, 2], from: "## A\nx\n## B\ny\n", to: "z\n## B\ny\n") == [1])
        #expect(NoteLines.map([1, 3], from: "a\n## B\nx\n## C\ny", to: "a\n## B x\n## C\ny") == [2])
    }

    @Test func linesPastTheEndAreDropped() {
        #expect(NoteLines.map([0, 5], from: "## A\nx", to: "## A\nx\n") == [0])
    }

    @Test func worksWithCRLFLineBreaks() {
        #expect(NoteLines.map([1], from: "a\r\n## B\r\nx\r\n", to: "a\r\nb\r\n## B\r\nx\r\n") == [2])
    }
}
