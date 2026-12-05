import Foundation
import Testing
@testable import VaultKit

/// Edit › Move Line Up, Move Line Down and Duplicate Line. Each case marks the selection with `⟦` and `⟧`, or the caret
/// with `|`, in the text before and after (see `MarkdownFormattingTests`). Tables, full of `|`, mark the caret with `‸`.
@Suite struct BlockMovesTests {
    static func unmark(_ marked: String) -> (text: String, selection: NSRange, caret: String) {
        let caret = (marked as NSString).range(of: "‸")
        guard caret.location != NSNotFound else {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            return (text, selection, "|")
        }
        return ((marked as NSString).replacingCharacters(in: caret, with: ""), NSRange(location: caret.location, length: 0), "‸")
    }

    static func mark(_ text: String, _ selection: NSRange, caret: String) -> String {
        guard selection.length == 0 else { return MarkdownFormattingTests.mark(text, selection) }
        return (text as NSString).replacingCharacters(in: selection, with: caret)
    }

    /// The folds whose first line starts with one of `folded`, as the editor would have them folded.
    static func folds(_ folded: [String], in text: String) -> [FoldRanges.Fold] {
        let nsText = text as NSString
        return FoldRanges(text).folds.filter { fold in
            folded.contains { nsText.substring(with: fold.header).hasPrefix($0) }
        }
    }

    func move(_ direction: BlockMoves.Direction, _ marked: String, folded: [String] = []) -> String? {
        let (text, selection, caret) = Self.unmark(marked)
        let blocks = LivePreview.analyze(text).blocks
        guard let move = BlockMoves.move(direction, in: text, selection: selection, blocks: blocks, folded: Self.folds(folded, in: text)) else {
            return nil
        }
        return Self.mark(TextEdit.applying(move.change.edits, to: text), move.change.selection, caret: caret)
    }

    func duplicate(_ marked: String, folded: [String] = []) -> String? {
        let (text, selection, caret) = Self.unmark(marked)
        let blocks = LivePreview.analyze(text).blocks
        guard let copy = BlockMoves.duplicate(in: text, selection: selection, blocks: blocks, folded: Self.folds(folded, in: text)) else {
            return nil
        }
        return Self.mark(TextEdit.applying(copy.change.edits, to: text), copy.change.selection, caret: caret)
    }

    // MARK: Lines

    @Test func aLineTradesPlacesWithTheOneNextToIt() {
        #expect(move(.up, "a\nb|\nc") == "b|\na\nc")
        #expect(move(.down, "a\nb|\nc") == "a\nc\nb|")
        #expect(move(.up, "# Title\nSome t|ext") == "Some t|ext\n# Title")
    }

    @Test func nothingMovesPastTheFirstOrLastLine() {
        #expect(move(.up, "a|\nb") == nil)
        #expect(move(.down, "a\nb|") == nil)
        #expect(move(.up, "|") == nil)
    }

    @Test func theLastLineKeepsTheNoteWithoutAFinalBreak() {
        #expect(move(.up, "a\nb|") == "b|\na")
        #expect(move(.down, "a|\nb") == "b\na|")
        #expect(move(.down, "a|\nb\n") == "b\na|\n")
    }

    @Test func eachLineKeepsItsOwnBreak() {
        #expect(move(.up, "a\r\nb|\r\nc") == "b|\r\na\r\nc")
        #expect(move(.down, "a|\r\nb") == "b\r\na|")
    }

    @Test func theSelectionMovesWithItsLines() {
        #expect(move(.down, "⟦a\nb⟧\nc") == "c\n⟦a\nb⟧")
        #expect(move(.up, "a\nb\n⟦c\nd⟧") == "a\n⟦c\nd⟧\nb")
        // A selection that ends where a line starts leaves that line where it is.
        #expect(move(.down, "⟦a\n⟧b\nc") == "b\n⟦a\n⟧c")
        #expect(move(.up, "a\nb⟦c\nd⟧e") == "b⟦c\nd⟧e\na")
    }

    // MARK: Lists

    @Test func anItemBringsTheItemsNestedUnderIt() {
        #expect(move(.up, "- A\n  - A1\n- B|\n  - B1") == "- B|\n  - B1\n- A\n  - A1")
        #expect(move(.down, "- A|\n  - A1\n- B\n  - B1\nend") == "- B\n  - B1\n- A|\n  - A1\nend")
        #expect(move(.down, "- A\n\t- A|1\n\t\t- deep\n\t- A2") == "- A\n\t- A2\n\t- A|1\n\t\t- deep")
    }

    @Test func blankLinesBetweenItemsStayWhereTheyAre() {
        #expect(move(.up, "- A\n\n- B|") == "- B|\n\n- A")
        #expect(move(.down, "- A|\n  - A1\n\n- B\nend") == "- B\n\n- A|\n  - A1\nend")
    }

    @Test func numberedItemsKeepTheNumbersWhereTheyStand() {
        #expect(move(.up, "1. one\n2. two|") == "1. two|\n2. one")
        #expect(move(.down, "1. o|ne\n2. two") == "1. two\n2. o|ne")
        #expect(move(.up, "9. nine\n10. te|n") == "9. te|n\n10. nine")
        #expect(move(.down, "9. ni|ne\n10. ten") == "9. ten\n10. ni|ne")
        // A bullet and a number keep their own markers.
        #expect(move(.up, "1. one\n- two|") == "- two|\n1. one")
    }

    @Test func selectedNumberedItemsKeepTheNumbersWhereTheyStand() {
        #expect(move(.down, "⟦1. Alpha\n2. Beta⟧\n3. Gama\n4. Delta") == "1. Gama\n⟦2. Alpha\n3. Beta⟧\n4. Delta")
        #expect(move(.up, "1. Alpha\n⟦2. Beta\n3. Gama⟧\n4. Delta") == "⟦1. Beta\n2. Gama⟧\n3. Alpha\n4. Delta")
        #expect(move(.down, "⟦1. A\n2. B\n3. C⟧\n4. D") == "1. D\n⟦2. A\n3. B\n4. C⟧")
        #expect(move(.down, "⟦1. A\n   - a1\n2. B⟧\n\n3. C") == "1. C\n\n⟦2. A\n   - a1\n3. B⟧")
        #expect(move(.up, "> 1. A\n> ⟦2. B\n> 3. C⟧") == "> ⟦1. B\n> 2. C⟧\n> 3. A")
        // With a bullet among them, only the first two numbers trade places.
        #expect(move(.down, "⟦1. A\n- B⟧\n2. C") == "1. C\n⟦2. A\n- B⟧")
        #expect(move(.up, "1. C\n⟦2. A\n- B⟧") == "⟦1. A\n- B⟧\n2. C")
    }

    /// A number that grows or shrinks a column, as from 9 to 10, moves the text after it, so the lines nested under
    /// the item move as far to stay nested.
    @Test func nestedLinesFollowANumberThatChangesWidth() {
        #expect(move(.down, "1. um\n2. do|is\n   - dois-a\n10. dez\n11. onze") == "1. um\n2. dez\n10. do|is\n    - dois-a\n11. onze")
        #expect(move(.up, "9. nove\n10. d|ez\n    - filho\n      - neto") == "9. d|ez\n   - filho\n     - neto\n10. nove")
        #expect(move(.down, "8. oito\n9. no|ve\n   - filho\n10. dez\n    - d1") == "8. oito\n9. dez\n   - d1\n10. no|ve\n    - filho")
        // A narrower number's children are still deeper than the wider item next to them.
        #expect(move(.up, "1. um\n2. dois\n   - dois-a\n10. d|ez\n11. onze") == "1. um\n2. d|ez\n10. dois\n    - dois-a\n11. onze")
        #expect(move(.up, "9. A\n   - A1\n10. B\n    - B|1") == "9. A\n   - A1\n   - B|1\n10. B")
        // A child moving to another parent goes as deep as that parent's text.
        #expect(move(.down, "8. oito\n9. nove\n   - fil|ho\n10. dez") == "8. oito\n9. nove\n10. dez\n    - fil|ho")
        #expect(move(.up, "10. A\n- B\n  - B|1") == "10. A\n    - B|1\n- B")
        // The child that takes a moving child's number takes its children along.
        #expect(move(.up, "- A\n- B\n  9. B|1\n  10. B2\n      - B2a") == "- A\n  9. B|1\n- B\n  9. B2\n     - B2a")
    }

    /// A tab that still reaches the item's text stays. One that falls short turns into spaces, so a line never mixes
    /// the two.
    @Test func tabbedNestedLinesStayTabbedWhileTheyReachTheText() {
        #expect(move(.down, "9. ni|ne\n\t- filho\n10. dez") == "9. dez\n10. ni|ne\n\t- filho")
        #expect(move(.down, "99. ni|ne\n\t- filho\n\t\t- neto\n100. cem") == "99. cem\n100. ni|ne\n     - filho\n         - neto")
        #expect(move(.up, "10. A\n- B\n\t- B|1") == "10. A\n\t- B|1\n- B")
        #expect(move(.up, "100. A\n- B\n\t- B|1") == "100. A\n       - B|1\n- B")
    }

    @Test func aFirstChildMovesUpUnderTheItemBeforeItsParent() {
        #expect(move(.up, "- A\n- B\n  - B|1\n  - B2") == "- A\n  - B|1\n- B\n  - B2")
        // Its next item takes its number.
        #expect(move(.up, "- A\n- B\n  1. B|1\n  2. B2") == "- A\n  1. B|1\n- B\n  1. B2")
        // With nothing before the parent, it stays.
        #expect(move(.up, "- A\n  - A|1") == nil)
        #expect(move(.up, "- A\n- B\n  - B|1") == "- A\n  - B|1\n- B")
    }

    @Test func aLastChildMovesDownIntoTheParentsNextItem() {
        #expect(move(.down, "- A\n  - A|1\n- B\n  - B1") == "- A\n- B\n  - A|1\n  - B1")
        #expect(move(.down, "- A\n  - A|1\n- B") == "- A\n- B\n  - A|1")
        #expect(move(.down, "- A\n  - A|1\n- B\n") == "- A\n- B\n  - A|1\n")
        // A numbered child takes the number of the child it goes before, or 1.
        #expect(move(.down, "- A\n  3. A|1\n- B\n  7. B1") == "- A\n- B\n  7. A|1\n  7. B1")
        #expect(move(.down, "- A\n  3. A|1\n- B") == "- A\n- B\n  1. A|1")
        // Two levels out, it stays.
        #expect(move(.down, "- A\n  - A1\n    - A1|a\n- B") == nil)
    }

    @Test func aChildStaysOutOfAFoldedItem() {
        #expect(move(.down, "- A\n  - A|1\n- B\n  - B1", folded: ["- B"]) == nil)
        #expect(move(.up, "- A\n  - A1\n- B\n  - B|1", folded: ["- A"]) == nil)
        // A folded item the child only passes doesn't stop it.
        #expect(move(.down, "- A\n  - A|1\n- B\n- C\n  - C1", folded: ["- C"]) == "- A\n- B\n  - A|1\n- C\n  - C1")
    }

    @Test func anItemNextToTextTradesPlacesWithTheLine() {
        #expect(move(.down, "- A|\npara") == "para\n- A|")
        #expect(move(.down, "para|\n- A\n  - A1") == "- A\npara|\n  - A1")
    }

    @Test func itemsInAQuoteMoveAmongThemselves() {
        #expect(move(.up, "> - a\n> - b|") == "> - b|\n> - a")
        #expect(move(.up, "> - a\n>   - a1\n> - b|") == "> - b|\n> - a\n>   - a1")
    }

    @Test func aMarkerInCodeIsntAnItem() {
        #expect(move(.up, "```\n- x\n- y|\n```") == "```\n- y|\n- x\n```")
    }

    // MARK: Blocks that stay whole

    @Test func theFrontmatterNeverMovesAndNothingCrossesIt() {
        #expect(move(.up, "---\ntitle: x\n---\nbo|dy\nmore") == nil)
        #expect(move(.up, "---\ntitle: x\n---\n- it|em") == nil)
        #expect(move(.down, "---\ntitle: x\n---\nbo|dy\nmore") == "---\ntitle: x\n---\nmore\nbo|dy")
        // Select All, which takes in the hidden frontmatter.
        #expect(move(.down, "⟦---\ntitle: x\n---\nbody\nmore⟧") == nil)
        #expect(move(.up, "⟦---\ntitle: x\n---\nbody⟧\nmore") == nil)
    }

    @Test func theFrontmattersLinesMoveAmongThemselvesWhenItShows() {
        #expect(move(.down, "---\na: 1|\nb: 2\n---\nbody") == "---\nb: 2\na: 1|\n---\nbody")
        #expect(move(.up, "---\na: 1|\nb: 2\n---\nbody") == nil)
        #expect(move(.down, "---\na: 1\nb: 2|\n---\nbody") == nil)
        #expect(move(.down, "---\na: ⟦1\nb: 2\n---\nbo⟧dy\nmore") == nil)
    }

    @Test func aLineJumpsOverAWholeCodeBlock() {
        #expect(move(.down, "para|\n```\ncode\n```\nafter") == "```\ncode\n```\npara|\nafter")
        #expect(move(.up, "before\n```swift\nlet a = 1\n```\npa|ra") == "before\npa|ra\n```swift\nlet a = 1\n```")
    }

    @Test func codeMovesInsideItsBlock() {
        #expect(move(.down, "```\non|e\ntwo\n```") == "```\ntwo\non|e\n```")
        #expect(move(.down, "```\none\ntw|o\n```") == nil)
        #expect(move(.up, "```\non|e\ntwo\n```") == nil)
        // On a fence, the whole block moves.
        #expect(move(.down, "```|\none\n```\nafter") == "after\n```|\none\n```")
        #expect(move(.down, "```\non⟦e\n```\naf⟧ter\nend") == "end\n```\non⟦e\n```\naf⟧ter")
    }

    @Test func aLineJumpsOverAWholeTable() {
        let table = "| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |"
        #expect(move(.down, "para‸\n\n\(table)\n\nafter") == "\npara‸\n\(table)\n\nafter")
        // The blank line under the table goes along, since a line right under a table is one of its rows.
        #expect(move(.down, "\npara‸\n\(table)\n\nafter") == "\n\(table)\n\npara‸\nafter")
        #expect(move(.up, "before\n\n\(table)\n\nafter‸\nend") == "before\n\nafter‸\n\(table)\n\nend")
        #expect(move(.up, "before\n\n\(table)\n\nafter‸") == "before\n\nafter‸\n\(table)\n")
        // Under a table that ends the note, the line would be a row.
        #expect(move(.down, "para‸\n\(table)") == nil)
    }

    @Test func aTableMovesWhole() {
        #expect(move(.down, "| a‸ |\n| - |\n| 1 |\n\nafter") == "after\n| a‸ |\n| - |\n| 1 |\n")
        #expect(move(.up, "before\n\n| a‸ |\n| - |\n| 1 |\n\nafter") == "before\n| a‸ |\n| - |\n| 1 |\n\n\nafter")
        #expect(move(.up, "before\n| a‸ |\n| - |\n| 1 |") == nil)
    }

    @Test func rowsMoveInsideTheirTable() {
        #expect(move(.down, "| a |\n| - |\n| 1‸ |\n| 2 |") == "| a |\n| - |\n| 2 |\n| 1‸ |")
        #expect(move(.up, "| a |\n| - |\n| 2 |\n| 1‸ |") == "| a |\n| - |\n| 1‸ |\n| 2 |")
        #expect(move(.up, "| a |\n| - |\n| 1‸ |\n| 2 |") == nil)
        #expect(move(.down, "| a |\n| - |\n| 1 |\n| 2‸ |") == nil)
    }

    @Test func aFoldedSectionMovesAndIsJumpedOverAsOne() {
        let note = "# A\ntext a\nmore a\n# B\ntext b"
        // A line next to a folded heading jumps over all of it.
        #expect(move(.up, "# A\ntext a\nmore a\n# B|", folded: ["# A"]) == "# B|\n# A\ntext a\nmore a")
        #expect(move(.up, "# A\ntext a\nmore a\n# B|\ntext b") == "# A\ntext a\n# B|\nmore a\ntext b")
        // B's line alone would leave its text in A's section.
        #expect(move(.up, "# A\ntext a\nmore a\n# B|\ntext b", folded: ["# A"]) == nil)
        // A folded heading brings the lines it hides.
        #expect(move(.down, "# A|\ntext a\nmore a\n# B\ntext b", folded: ["# A"]) == "# B\ntext b\n# A|\ntext a\nmore a")
        #expect(move(.down, note.replacing("# A", with: "# A|"), folded: ["# A"]) != move(.down, note.replacing("# A", with: "# A|")))
    }

    @Test func aFoldedCalloutIsJumpedOverAsOne() {
        let callout = "> [!faq]- Title\n> body\n> more"
        // Right under the callout, the line would join it, so it goes past the blank line too.
        #expect(move(.down, "para|\n\(callout)\n\nafter", folded: ["> [!faq]"]) == "\(callout)\n\npara|\nafter")
        #expect(move(.down, "para|\n\(callout)", folded: ["> [!faq]"]) == nil)
        #expect(move(.down, "para|\n\(callout)\n\nafter") == "> [!faq]- Title\npara|\n> body\n> more\n\nafter")
    }

    /// A folded list item or callout passes one block per press, the next paragraph or table, and the blank lines
    /// between the two stay put, so no paragraph continues its last line and joins the fold.
    @Test func aFoldedBlockPassesOneBlockAtATime() {
        #expect(move(.down, "x\n\n- al|fa\n  - c\n\npara\n\nz\n", folded: ["- alfa"]) == "x\n\npara\n\n- al|fa\n  - c\n\nz\n")
        let callout = "> [!tip]- Di|ca\n> a\n> b"
        #expect(move(.down, "intro\n\n\(callout)\n\nXis\nfim\n", folded: ["> [!tip]"]) == "intro\n\nXis\nfim\n\n\(callout)\n")
        #expect(move(.up, "intro\n\nXis\n\n\(callout)\n", folded: ["> [!tip]"]) == "intro\n\n\(callout)\n\nXis\n")
        // With no blank line between them, the block takes the blank lines past the paragraph along.
        #expect(move(.up, "intro\n\nXis\n\(callout)\n\n", folded: ["> [!tip]"]) == "intro\n\(callout)\n\nXis\n\n")
        // With no blank line past the paragraph either, no place keeps it out.
        #expect(move(.up, "Xis\n\(callout)\n", folded: ["> [!tip]"]) == nil)
    }

    /// One press each way passes the same block, a whole table or paragraph, so the block comes back where it was.
    @Test func aFoldedBlockMovesBackWhereItCameFrom() {
        let table = "| a |\n| - |"
        let item = "- al‸fa\n  - c"
        let cases = [
            ("\(item)\n\n\(table)\n\nz", "\(table)\n\n\(item)\n\nz"),
            ("\(item)\n\npara\nz", "para\nz\n\n\(item)"),
            ("\(item)\n\npara\nz\n\nend", "para\nz\n\n\(item)\n\nend"),
        ]
        for (before, after) in cases {
            #expect(move(.down, before, folded: ["- alfa"]) == after)
            #expect(move(.up, after, folded: ["- alfa"]) == before)
        }
    }

    /// A list item with its nested lines, a heading and a paragraph are each a block, even with no blank line between
    /// them.
    @Test func aFoldedBlockPassesOnlyTheFirstOfBlocksThatTouch() {
        let callout = "> [!tip]- Di|ca\n> a"
        let cases = [
            ("\(callout)\n\n- one\n  - deep\n- two", "- one\n  - deep\n\n\(callout)\n- two"),
            ("\(callout)\n\npara\n- x\n- y", "para\n\n\(callout)\n- x\n- y"),
        ]
        for (before, after) in cases {
            #expect(move(.down, before, folded: ["> [!tip]"]) == after)
        }
        // So does a list item that ends with a folded one.
        #expect(move(.down, "- A|\n  - B\n    - b1\n\npara\n\nz", folded: ["  - B"]) == "para\n\n- A|\n  - B\n    - b1\n\nz")
        #expect(move(.up, "para\n\n- A|\n  - B\n    - b1\n\nz", folded: ["  - B"]) == "- A|\n  - B\n    - b1\n\npara\n\nz")
        // Past the heading alone, the text under it would continue the callout, so it only goes past the blank line.
        #expect(move(.down, "\(callout)\n\n# H\ntext", folded: ["> [!tip]"]) == "\n\(callout)\n# H\ntext")
        // Moving up, only the block right above goes past.
        #expect(move(.up, "- one\n- two\n\n\(callout)", folded: ["> [!tip]"]) == "- one\n\(callout)\n\n- two")
        #expect(move(.up, "# H\ntext\n\n\(callout)", folded: ["> [!tip]"]) == "# H\n\(callout)\n\ntext")
    }

    /// A folded callout nested in another one passes the blocks inside its parent and stops at the parent's title and
    /// at its last line.
    @Test func aFoldedNestedCalloutStaysInItsParent() {
        let inner = "> > [!todo]- In|ner\n> > - [ ] a"
        let outer = "> [!note] Outer"
        // Right under the title, nothing in the parent is left to pass.
        #expect(move(.up, "Intro\n\n\(outer)\n\(inner)\n\nend", folded: ["> > [!todo]"]) == nil)
        // The paragraph above would run on from the callout's last line, so it stays put too.
        #expect(move(.up, "Intro\n\n\(outer)\n> para line\n\(inner)\n\nend", folded: ["> > [!todo]"]) == nil)
        #expect(move(.up, "Intro\n\n\(outer)\n> para line\n>\n\(inner)\n\nend", folded: ["> > [!todo]"]) == "Intro\n\n\(outer)\n\(inner)\n>\n> para line\n\nend")
        let below = "\(outer)\n\(inner)\n>\n> outer text after\n\nend para\n"
        let passed = "\(outer)\n> outer text after\n>\n\(inner)\n\nend para\n"
        #expect(move(.down, below, folded: ["> > [!todo]"]) == passed)
        #expect(move(.down, passed, folded: ["> > [!todo]"]) == nil)
        #expect(move(.up, passed, folded: ["> > [!todo]"]) == below)
        #expect(move(.down, "\(outer)\n\(inner)\n\n# Next", folded: ["> > [!todo]"]) == nil)
        // A line that runs on from the callout's last line goes along with it.
        let tail = "\(outer)\n>\n\(inner)\n> tail line\n>\n> para line\n\nend"
        #expect(move(.down, tail, folded: ["> > [!todo]"]) == "\(outer)\n>\n> para line\n>\n\(inner)\n> tail line\n\nend")
        let note = "# N\n\n\(outer)\n> para line\n\(inner)\n> > - [ ] b\n> tail line\n\n> [!faq]- Folded\n> hidden\n\nend\n"
        #expect(move(.up, note, folded: ["> > [!todo]", "> [!faq]"]) == nil)
        #expect(move(.down, note, folded: ["> > [!todo]", "> [!faq]"]) == nil)
    }

    /// Outside quotes, a folded block right above a folded section still goes past the whole section.
    @Test func aFoldedBlockGoesPastAFoldedSection() {
        let callout = "> [!tip]- Di|ca\n> a"
        #expect(move(.down, "\(callout)\n# A\ntext a\n\n# B\n\ntext b", folded: ["> [!tip]", "# A"]) == "# A\ntext a\n\n# B\n\(callout)\n\ntext b")
    }

    /// A folded block passes a paragraph only where the paragraph stays a block of its own, not right under a list
    /// item or another paragraph that it would run on from.
    @Test func aFoldedBlockLeavesNoParagraphRunningOn() {
        #expect(move(.down, "- beta\n- al|fa\n  - c\n\np3\np4\n\nend\n", folded: ["- alfa"]) == nil)
        #expect(move(.down, "para\n> [!tip]- Di|ca\n> a\n\np3\n\nend\n", folded: ["> [!tip]"]) == nil)
        // Under a heading or a blank line, the paragraph starts a block of its own.
        #expect(move(.down, "# H\n> [!tip]- Di|ca\n> a\n\np3\n\nend\n", folded: ["> [!tip]"]) == "# H\np3\n\n> [!tip]- Di|ca\n> a\n\nend\n")
        #expect(move(.down, "- beta\n\n- al|fa\n  - c\n\np3\n\nend\n", folded: ["- alfa"]) == "- beta\n\np3\n\n- al|fa\n  - c\n\nend\n")
    }

    /// The lines a move jumps over keep their text, so the editor's fold of them stays folded through each edit.
    @Test func aFoldThatIsJumpedOverStaysFolded() {
        // The fold's first line before the move, and after it when a number changes.
        let cases: [(BlockMoves.Direction, String, String, String?)] = [
            (.up, "# A\ntext a\nmore a\n# B|\n", "# A", nil),
            (.down, "# B|\n# A\ntext a\nmore a\n\nend", "# A", nil),
            (.up, "- A\n  - A1\n  - A2\n- B|\n", "- A", nil),
            (.down, "- B|\n- A\n  - A1\n  - A2", "- A", nil),
            (.up, "1. A\n   1. A1\n2. B|\n", "1. A", "2. A"),
            (.down, "para|\n> [!faq]- Title\n> body\n\nafter", "> [!faq]", nil),
        ]
        for (direction, marked, header, headerAfter) in cases {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            let folds = Self.folds([header], in: text)
            let move = BlockMoves.move(direction, in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: folds)
            #expect(move != nil, "\(marked)")
            var state = FoldState(folds)
            var current = text
            // The text view makes the last edit first, so the ranges before it still hold.
            for edit in move?.change.edits.reversed() ?? [] {
                current = TextEdit.applying([edit], to: current)
                let newLength = (edit.replacement as NSString).length
                let trackerEdit = LivePreviewTracker.Edit(range: NSRange(location: edit.range.location, length: newLength), changeInLength: newLength - edit.range.length)
                #expect(state.apply(trackerEdit, in: current as NSString).isEmpty, "\(marked) unfolded at \(edit)")
            }
            #expect(state.folds.count == 1, "\(marked)")
            if let fold = state.folds.first {
                #expect((current as NSString).substring(with: fold.header).hasPrefix(headerAfter ?? header), "\(marked)")
            }
        }
    }

    /// Where the folds start afterwards, so the editor can fold them again.
    @Test func theMoveSaysWhereItsFoldsWent() {
        func headers(_ direction: BlockMoves.Direction, _ marked: String, folded: [String]) -> [String] {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            guard let move = BlockMoves.move(direction, in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: Self.folds(folded, in: text)) else {
                return []
            }
            let after = TextEdit.applying(move.change.edits, to: text) as NSString
            return move.foldsAfter.map { after.substring(with: $0.header) }
        }
        #expect(headers(.down, "# A|\ntext a\n# B\ntext b", folded: ["# A"]) == ["# A\n"])
        #expect(headers(.down, "# A|\ntext a\n# B\ntext b", folded: ["# A", "# B"]) == ["# A\n", "# B\n"])
        #expect(headers(.up, "intro\n\n- A|\n  - A1\n- B", folded: ["- A"]) == ["- A\n"])
        #expect(headers(.down, "- A|\n  - A1\n- B\n  - B1", folded: ["- A", "- B"]) == ["- A\n", "- B\n"])
        // A fold that ends up last loses its final line break, which opens it, so the editor folds it again.
        #expect(headers(.up, "- A\n  - A1\n- B|", folded: ["- A"]) == ["- A\n"])
        // So does a fold over lines that move with a number that changes width.
        #expect(headers(.up, "9. A\n   - A1\n10. B|\n", folded: ["9. A"]) == ["10. A\n"])
        #expect(headers(.down, "9. B|\n10. A\n    - A1", folded: ["10. A"]) == ["9. A\n"])
        #expect(move(.up, "9. A\n   - A1\n10. B|\n", folded: ["9. A"]) == "9. B|\n10. A\n    - A1\n")
        #expect(move(.down, "9. B|\n10. A\n    - A1", folded: ["10. A"]) == "9. A\n   - A1\n10. B|")
        // A fold the move neither carries nor jumps over stays where it is.
        #expect(headers(.down, "# A|\ntext a\n# B\ntext b\n# C\ntext c", folded: ["# A", "# C"]) == ["# A\n", "# C\n"])
    }

    @Test func theMoveSaysWhereItsFoldsWereBeforeIt() {
        let (text, selection) = MarkdownFormattingTests.unmark("# A|\ntext a\n# B\ntext b\n# C\ntext c")
        let folds = Self.folds(["# A", "# B", "# C"], in: text)
        let move = BlockMoves.move(.down, in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: folds)
        #expect(move?.foldsBefore == folds)
        #expect(move?.foldsAfter.count == folds.count)
    }

    /// Undo puts back the text a move changed, which unfolds the folds the move carried, and Redo makes the move
    /// again. Folding again the folds the move had before it, after Undo, and after it, after Redo, leaves the note
    /// folded as it was each time.
    @Test func foldsComeBackWithUndoAndRedo() throws {
        let cases: [(BlockMoves.Direction, String, [String])] = [
            (.down, "# A|\ntext a\n# B\ntext b", ["# A"]),
            (.down, "# A|\ntext a\n# B\ntext b\n# C\ntext c", ["# A", "# B", "# C"]),
            (.up, "intro\n\n- A|\n  - A1\n- B", ["- A"]),
            (.up, "- A\n  - A1\n- B|", ["- A"]),
            (.down, "- A|\n  - A1\n- B\n  - B1", ["- A", "- B"]),
            (.up, "1. A\n   1. A1\n2. B|\n   1. B1", ["1. A", "2. B"]),
            (.down, "para|\n> [!faq]- Title\n> body\n\nafter", ["> [!faq]"]),
            (.down, "- A\n  - A|1\n    - A11\n- B\n  - B1", ["  - A1"]),
            (.up, "## A\ntext a\n## B|\ntext b\n", ["## B"]),
            (.down, "# P1\n## S2|\ns2\n# P2\n## S3\ns3\n# P3\np3", ["## S2", "# P2"]),
            (.down, "## A\ntext a|\n## B\ntext b\n## C\nc", ["## B"]),
        ]
        for (direction, marked, folded) in cases {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            let before = FoldState(Self.folds(folded, in: text))
            let move = try #require(
                BlockMoves.move(direction, in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: before.folds),
                "\(marked)"
            )
            // The text view makes the last edit first, and Undo takes back the first one it made last.
            var current = text
            var state = before
            let redo = Array(move.change.edits.reversed())
            let undo = Self.apply(redo, to: &current, folds: &state).reversed()
            state.restore(move.foldsAfter, in: current)
            let after = state
            let moved = current

            _ = Self.apply(Array(undo), to: &current, folds: &state)
            #expect(current == text, "\(marked)")
            state.restore(move.foldsBefore, in: current)
            #expect(state == before, "\(marked) after Undo")

            _ = Self.apply(redo, to: &current, folds: &state)
            #expect(current == moved, "\(marked)")
            state.restore(move.foldsAfter, in: current)
            #expect(state == after, "\(marked) after Redo")
        }
    }

    /// Duplicate Line folds the copy of a folded block in the same Undo step: Undo takes the copy away and leaves the
    /// original folded, and Redo brings the copy back folded.
    @Test func aFoldedCopyGoesAndComesBackWithUndoAndRedo() throws {
        let cases: [(String, [String])] = [
            ("# A|\ntext a\n# B\ntext b", ["# A"]),
            ("# A|\ntext a", ["# A"]),
            ("- A|\n  - A1\n- B", ["- A"]),
            ("> [!faq]- Q|\n> answer", ["> [!faq]"]),
        ]
        for (marked, folded) in cases {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            let before = FoldState(Self.folds(folded, in: text))
            let copy = try #require(
                BlockMoves.duplicate(in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: before.folds), "\(marked)"
            )
            var current = text
            var state = before
            let redo = Array(copy.change.edits.reversed())
            let undo = Self.apply(redo, to: &current, folds: &state).reversed()
            state.restore(copy.foldsAfter, in: current)
            #expect(state.folds.count == 2 * before.folds.count, "\(marked)")
            let after = state
            let copied = current

            _ = Self.apply(Array(undo), to: &current, folds: &state)
            #expect(current == text, "\(marked)")
            state.restore(copy.foldsBefore, in: current)
            #expect(state == before, "\(marked) after Undo")

            _ = Self.apply(redo, to: &current, folds: &state)
            #expect(current == copied, "\(marked)")
            state.restore(copy.foldsAfter, in: current)
            #expect(state == after, "\(marked) after Redo")
        }
    }

    /// Makes `edits` one at a time, moving the folds along as the editor does, and returns what takes each back.
    static func apply(_ edits: [TextEdit], to text: inout String, folds: inout FoldState) -> [TextEdit] {
        var inverses: [TextEdit] = []
        for edit in edits {
            let newLength = (edit.replacement as NSString).length
            inverses.append(TextEdit(range: NSRange(location: edit.range.location, length: newLength), replacement: (text as NSString).substring(with: edit.range)))
            text = TextEdit.applying([edit], to: text)
            folds.apply(LivePreviewTracker.Edit(range: NSRange(location: edit.range.location, length: newLength), changeInLength: newLength - edit.range.length), in: text as NSString)
            folds.keepOnly(foldsIn: FoldRanges(text))
        }
        return inverses
    }

    // MARK: Sections

    @Test func aFoldedHeadingMovesPastWholeSections() {
        // The bug: B went up past "text a" alone and its fold took that line in.
        #expect(move(.up, "## A\ntext a\n## B|\ntext b\n", folded: ["## B"]) == "## B|\ntext b\n## A\ntext a\n")
        #expect(move(.down, "## A|\ntext a\n## B\ntext b\n", folded: ["## A"]) == "## B\ntext b\n## A|\ntext a\n")
        // A section of a higher level goes by whole, and the blank lines between stay put.
        #expect(move(.down, "# P1\n## S2|\ns2\n\n# P2\n## S3\ns3", folded: ["## S2"]) == "# P1\n# P2\n## S3\ns3\n\n## S2|\ns2")
        // Under a heading of a higher level, it goes above that heading and the lines between.
        #expect(move(.up, "# P1\np1\n## S1|\ns1", folded: ["## S1"]) == "## S1|\ns1\n# P1\np1")
        // A deeper section moves inside the one it's in.
        #expect(move(.up, "# P\n## A\na\n## B|\nb\n# Q", folded: ["## B"]) == "# P\n## B|\nb\n## A\na\n# Q")
    }

    @Test func aFoldedHeadingStaysWhereNoPlaceKeepsItsLines() {
        // The lines before the first heading would join its section.
        #expect(move(.up, "intro line\n# A|\ntext a\n# B\ntext b", folded: ["# A"]) == nil)
        // Past a folded heading of a higher level, it would join that heading's section.
        #expect(move(.down, "# P1\n## S1\ns1\n## S2|\ns2\n# P2\n## S3\ns3", folded: ["## S2", "# P2"]) == nil)
        #expect(move(.down, "# P1\n## S2|\ns2\n# P2\n## S3\ns3\n# P3\np3", folded: ["## S2", "# P2"]) == "# P1\n# P2\n## S3\ns3\n# P3\np3\n## S2|\ns2")
    }

    /// A heading's line alone, moving away from the lines under it, leaves them in the folded section above. No place
    /// further on fixes that, so the move stops at once rather than trying every line of a long note.
    @Test func aMoveNoPlaceCanFixStopsAtOnce() {
        let body = (1...3000).map { "b\($0)" }.joined(separator: "\n")
        let note = "# A\na\n# B\n" + body
        let caret = NSRange(location: ("# A\na\n# B" as NSString).length, length: 0)
        for direction in [BlockMoves.Direction.up, .down] {
            let clock = ContinuousClock()
            let elapsed = clock.measure {
                #expect(BlockMoves.move(direction, in: note, selection: caret, blocks: LivePreview.analyze(note).blocks, folded: Self.folds(["# A"], in: note)) == nil)
            }
            #expect(elapsed < .seconds(2), "\(direction)")
        }
    }

    /// A fold whose kind changed while it was folded, as a callout whose sign went from `+` to `-`, still moves along.
    @Test func aFoldWhoseKindChangedStillMoves() throws {
        let (text, selection) = MarkdownFormattingTests.unmark("p|\n> [!faq]- Q\n> x\n\nafter")
        let fold = try #require(FoldRanges(text.replacing("]-", with: "]+")).folds.first)
        let move = try #require(BlockMoves.move(.down, in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: [fold]))
        #expect(move.foldsBefore == [fold])
        #expect(move.foldsAfter.map(\.header.location) == [0])
    }

    @Test func aLineGoesPastAFoldedSectionToTheNextOne() {
        // Down, it lands under the heading that ends the folded section.
        #expect(move(.down, "## A\ntext a|\n## B\ntext b\n## C\nc", folded: ["## B"]) == "## A\n## B\ntext b\n## C\ntext a|\nc")
        #expect(move(.down, "## A\ntext a|\n## B\ntext b\n\n## C\nc", folded: ["## B", "## C"]) == nil)
        // Past the note's last folded section there's no such heading.
        #expect(move(.down, "## A\ntext a|\n## B\ntext b", folded: ["## B"]) == nil)
        // Up, it lands above the folded section's heading.
        #expect(move(.up, "## A\na\n## B\nb\n## C\nc|", folded: ["## B"]) == "## A\na\nc|\n## B\nb\n## C")
        #expect(move(.up, "## A\na\n## B\nb\n## C\nc|", folded: ["## A", "## B"]) == "c|\n## A\na\n## B\nb\n## C")
    }

    /// Every move and copy leaves each fold over the lines it hid, as a fresh `FoldRanges` of the new text folds
    /// them. The lines of these notes differ, so a line's text tells where it went.
    @Test func everyFoldKeepsItsLines() throws {
        let notes = [
            "intro line\n# A\ntext a\n# B\ntext b",
            "# P1\n## S1\ns1\n## S2\ns2\n# P2\n## S3\ns3",
            "## A\ntext a\n## B\ntext b\n",
            "# H\npara\n- a\n  - a1\n- b\n  - b1\nplain\n> [!faq]- Q\n> ans\n\n## K\nk",
            "T\n===\nt\n# U\nu\n## V\nv\n### W\nw",
            "---\nx: 1\n---\nfront\n# A\na\n\n# B\nb\n",
            "1. one\n   - one a\n2. two\n   - two a\n\n> [!note]- N\n> n1\n> n2\nlast",
        ]
        var moves = 0
        for note in notes {
            let all = FoldRanges(note).folds
            let starts = (note as NSString).components(separatedBy: "\n").indices.compactMap { NoteLines.location(ofLine: $0, in: note as NSString) }
            for mask in 1..<(1 << all.count) {
                let folded = all.indices.filter { mask & (1 << $0) != 0 }.map { all[$0] }
                // The editor never has the caret inside a fold.
                let carets = starts.filter { start in !folded.contains { NSLocationInRange(start, $0.body) } }
                for caret in carets {
                    let selection = NSRange(location: caret, length: 0)
                    let blocks = LivePreview.analyze(note).blocks
                    for direction in [BlockMoves.Direction.up, .down] {
                        if let move = BlockMoves.move(direction, in: note, selection: selection, blocks: blocks, folded: folded) {
                            try Self.expectFoldsKeepTheirLines(folded, from: note, after: move, copies: false)
                            moves += 1
                        }
                    }
                    if let copy = BlockMoves.duplicate(in: note, selection: selection, blocks: blocks, folded: folded) {
                        try Self.expectFoldsKeepTheirLines(folded, from: note, after: copy, copies: true)
                    }
                }
            }
        }
        #expect(moves > 500)
    }

    /// Each of `folded` hides, after `move`, the lines it hides in `note`, where its first line went, and so do the
    /// copies Duplicate Line made. The move reports those folds as they are afterwards, and the folds before it fit the note Undo brings back.
    private static func expectFoldsKeepTheirLines(_ folded: [FoldRanges.Fold], from note: String, after move: BlockMoves.Move, copies: Bool) throws {
        let before = note as NSString
        let text = TextEdit.applying(move.change.edits, to: note)
        let after = text as NSString
        let ranges = FoldRanges(text)
        // A numbered item can take another number.
        func firstLine(_ fold: FoldRanges.Fold, in text: NSString) -> String {
            text.substring(with: fold.header).trimmingCharacters(in: .newlines).replacing(/^\d+\./, with: "")
        }
        func hidden(_ fold: FoldRanges.Fold, in text: NSString) -> String {
            text.substring(with: fold.body).trimmingCharacters(in: .newlines)
        }
        for fold in folded {
            let header = firstLine(fold, in: before)
            let found = ranges.folds.filter { firstLine($0, in: after) == header }
            #expect(copies ? !found.isEmpty : found.count == 1, "\(note) \(header)")
            for moved in found {
                #expect(hidden(moved, in: after) == hidden(fold, in: before), "\(note) \(header)")
                #expect(move.foldsAfter.contains(moved), "\(note) \(header)")
            }
        }
        #expect(move.foldsBefore == folded, "\(note)")
        for fold in move.foldsAfter {
            #expect(ranges.folds.contains(fold), "\(note)")
        }
        // Undo makes the old text again, where the folds before fit.
        let undone = FoldRanges(note)
        #expect(move.foldsBefore.allSatisfy { undone.folds.contains($0) }, "\(note)")
    }

    // MARK: Duplicate

    @Test func duplicateCopiesTheCaretsLineBelowIt() {
        #expect(duplicate("a|\nb") == "a\na|\nb")
        #expect(duplicate("a\nb|") == "a\nb\nb|")
        #expect(duplicate("a\r\nb|") == "a\r\nb\r\nb|")
        #expect(duplicate("|") == "\n|")
    }

    @Test func duplicateCopiesTheSelectedLines() {
        #expect(duplicate("⟦a\nb⟧\nc") == "a\nb\n⟦a\nb⟧\nc")
        #expect(duplicate("⟦a\n⟧b") == "a\n⟦a\n⟧b")
    }

    @Test func duplicateCopiesASelectionInsideALineRightAfterIt() {
        #expect(duplicate("x⟦yz⟧w") == "xyz⟦yz⟧w")
        #expect(duplicate("⟦whole line⟧\nnext") == "whole line⟦whole line⟧\nnext")
    }

    @Test func aCopiedRowStaysInItsTable() {
        let table = "| a |\n| - |\n| 1 |"
        #expect(duplicate("\(table)\n| 2‸ |") == "\(table)\n| 2 |\n| 2‸ |")
        #expect(duplicate("\(table)\n| 2‸ |\n") == "\(table)\n| 2 |\n| 2‸ |\n")
        // A whole table at the end of the note gets a blank line before its copy, or the copy would join it.
        #expect(duplicate("| a‸ |\n| - |\n| 1 |") == "\(table)\n\n| a‸ |\n| - |\n| 1 |")
    }

    @Test func duplicateCopiesWhatAMoveWouldMove() {
        #expect(duplicate("- A|\n  - A1\n- B") == "- A\n  - A1\n- A|\n  - A1\n- B")
        #expect(duplicate("# A|\ntext\n# B", folded: ["# A"]) == "# A\ntext\n# A|\ntext\n# B")
        #expect(duplicate("```|\ncode\n```") == "```\ncode\n```\n```|\ncode\n```")
        #expect(duplicate("```\nco|de\n```") == "```\ncode\nco|de\n```")
    }

    @Test func aFoldedBlocksCopyComesInFolded() throws {
        func copies(_ marked: String, folded: [String]) throws -> [String] {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            let copy = try #require(BlockMoves.duplicate(in: text, selection: selection, blocks: LivePreview.analyze(text).blocks, folded: Self.folds(folded, in: text)))
            let after = TextEdit.applying(copy.change.edits, to: text) as NSString
            #expect(copy.foldsAfter.allSatisfy { FoldRanges(after as String).folds.contains($0) })
            return copy.foldsAfter.map { "\(after.substring(with: $0.header))\(after.substring(with: $0.body))" }
        }
        #expect(try copies("# A|\ntext\n# B", folded: ["# A"]) == ["# A\ntext\n", "# A\ntext\n"])
        #expect(try copies("- A|\n  - A1\n- B", folded: ["- A"]) == ["- A\n  - A1\n", "- A\n  - A1\n"])
        // At the end of the note, the original's fold gets the line break the copy adds.
        #expect(try copies("# A|\ntext", folded: ["# A"]) == ["# A\ntext\n", "# A\ntext"])
    }

    @Test func aFoldedCalloutsCopyIsACalloutOfItsOwn() {
        let callout = "> [!faq]- Q\n> answer"
        #expect(duplicate("> [!faq]- Q|\n> answer\n\nnext", folded: ["> [!faq]"]) == "\(callout)\n\n> [!faq]- Q|\n> answer\n\nnext")
        #expect(duplicate("> [!faq]- Q|\n> answer", folded: ["> [!faq]"]) == "\(callout)\n\n> [!faq]- Q|\n> answer")
        // An open callout's lines copy as Obsidian copies lines.
        #expect(duplicate("⟦> [!faq]- Q\n> answer⟧\n\nnext") == "\(callout)\n⟦\(callout)⟧\n\nnext")
    }

    @Test func duplicateLeavesTheFrontmatterAlone() {
        #expect(duplicate("⟦---\na: 1\n---\nbody⟧") == nil)
        #expect(duplicate("---\na: 1|\n---\nbody") == "---\na: 1\na: 1|\n---\nbody")
        #expect(duplicate("---\na: 1\n---\nbo|dy") == "---\na: 1\n---\nbody\nbo|dy")
    }

    /// No edit for a line below the frontmatter starts inside it, where the editor would refuse it.
    @Test func noEditStartsInTheFrontmatter() {
        let note = "---\ntitle: x\n---\nfirst\n- a\n  - b\n- c\n```\ncode\n```\n| a |\n| - |\n| 1 |\nlast"
        let end = ("---\ntitle: x\n---\n" as NSString).length
        let text = note as NSString
        for location in end...text.length {
            for direction in [BlockMoves.Direction.up, .down] {
                let move = BlockMoves.move(direction, in: note, selection: NSRange(location: location, length: 0), blocks: LivePreview.analyze(note).blocks)
                #expect(move?.change.edits.allSatisfy { $0.range.location >= end } ?? true, "\(direction) at \(location)")
            }
        }
    }
}

private extension FoldState {
    /// Folds `folds` again, as the editor does after a move, Undo or Redo.
    mutating func restore(_ folds: [Fold], in text: String) {
        refoldable(folds, of: FoldRanges(text), in: text as NSString).forEach { insert($0) }
    }
}
