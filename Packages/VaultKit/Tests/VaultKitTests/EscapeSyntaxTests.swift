import Testing
@testable import VaultKit

struct EscapeSyntaxTests {
    private func runs(_ note: String) -> [InlineRun] {
        guard case .paragraph(let runs)? = ReadingModel.blocks(for: note).first else { return [] }
        return runs
    }

    @Test func backslashStopsATagInReadingView() {
        #expect(runs("a \\#tag b") == [InlineRun(text: "a #tag b")])
        #expect(runs("**a** \\#tag #real") == [
            InlineRun(text: "a", style: .bold), InlineRun(text: " #tag "), InlineRun(text: "#real", kind: .tag("real")),
        ])
    }

    @Test func backslashStopsAWikilinkInReadingView() {
        #expect(runs("x \\[[Nota]] y") == [InlineRun(text: "x [[Nota]] y")])
        // An escaped backslash leaves the link alone.
        #expect(runs("x \\\\[[Nota]]") == [InlineRun(text: "x \\"), InlineRun(text: "Nota", kind: .wikiLink(WikiLink(target: "Nota")))])
    }

    @Test func readsEscapesInsideContainersAndAfterEntities() {
        guard case .quote(let quoted)? = ReadingModel.blocks(for: "> &amp; \\#tag").first,
              case .paragraph(let runs)? = quoted.first else {
            Issue.record("no quote")
            return
        }
        #expect(runs == [InlineRun(text: "& #tag")])
        guard case .list(let list)? = ReadingModel.blocks(for: "---\na: 1\n---\n- \\[[Nota]] %%c%% $x$").first,
              case .paragraph(let item)? = list.items.first?.blocks.first else {
            Issue.record("no list")
            return
        }
        // The comment leaves its spaces.
        #expect(item.first == InlineRun(text: "[[Nota]]  "))
    }

    @Test func editorSkipsAnEscapedWikilink() {
        #expect(InlineScanner.matches(in: "\\[[Nota]]").isEmpty)
        #expect(InlineScanner.matches(in: "\\\\[[Nota]]").count == 1)
    }

    @Test func walksTextAgainstItsSource() {
        #expect(ReadingModel.escapedOffsets(in: "a #b [c", source: "a \\#b \\[c") == [2, 5])
        #expect(ReadingModel.escapedOffsets(in: "é & #x", source: "é &amp; \\#x") == [5])
        #expect(ReadingModel.escapedOffsets(in: "&nada; #x", source: "&nada; \\#x") == [7])
    }
}
