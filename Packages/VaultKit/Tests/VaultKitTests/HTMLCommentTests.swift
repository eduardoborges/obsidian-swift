import Testing
@testable import VaultKit

struct HTMLCommentTests {
    @Test func hidesCommentBlocks() {
        #expect(ReadingModel.blocks(for: "a\n\n<!-- hidden -->\n\nb") == [.paragraph([InlineRun(text: "a")]), .paragraph([InlineRun(text: "b")])])
        #expect(ReadingModel.blocks(for: "<!--\nmany\n\nlines\n-->\nafter") == [.paragraph([InlineRun(text: "after")])])
        #expect(ReadingModel.blocks(for: "<!-- open to the end\n\nstill hidden").isEmpty)
    }

    @Test func hidesInlineComments() {
        #expect(ReadingModel.blocks(for: "a <!-- x --> b") == [.paragraph([InlineRun(text: "a  b")])])
    }

    @Test func keepsTheRestOfAnHTMLBlock() {
        #expect(ReadingModel.blocks(for: "<table>\n<!-- c -->\n<tr><td>shown</td></tr>\n</table>")
            == [.html("<table>\n\n<tr><td>shown</td></tr>\n</table>\n")])
    }
}
