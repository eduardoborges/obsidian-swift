import Foundation
import Testing
@testable import VaultKit

struct FootnoteTests {
    private func reference(_ number: Int, _ label: String?) -> InlineRun {
        InlineRun(text: String(number), kind: .footnote(FootnoteMark(number: number, label: label)))
    }

    private func footnotes(_ blocks: [Block]) -> [Footnote] {
        guard case .footnotes(let footnotes)? = blocks.last else { return [] }
        return footnotes
    }

    @Test func numbersReferencesAndListsDefinitionsAtTheEnd() {
        let blocks = ReadingModel.blocks(for: "Text[^1] more.\n\n[^1]: The note.\n")
        #expect(blocks == [
            .paragraph([InlineRun(text: "Text"), reference(1, "1"), InlineRun(text: " more.")]),
            .footnotes([Footnote(number: 1, label: "1", blocks: [.paragraph([InlineRun(text: "The note.")])], referenceBlock: 0)]),
        ])
    }

    @Test func numbersNamedFootnotesInTheOrderOfFirstUse() {
        let blocks = ReadingModel.blocks(for: "B[^b] A[^a]\n\nB again[^b]\n\n[^a]: A.\n[^b]: B.")
        #expect(blocks.first == .paragraph([InlineRun(text: "B"), reference(1, "b"), InlineRun(text: " A"), reference(2, "a")]))
        #expect(blocks[1] == .paragraph([InlineRun(text: "B again"), reference(1, "b")]))
        #expect(footnotes(blocks).map(\.label) == ["b", "a"])
        #expect(footnotes(blocks).map(\.referenceBlock) == [0, 0])
    }

    @Test func keepsADefinitionThatIsOnlyAURL() {
        let blocks = ReadingModel.blocks(for: "See[^1].\n\n[^1]: https://example.com")
        #expect(blocks.first == .paragraph([InlineRun(text: "See"), reference(1, "1"), InlineRun(text: ".")]))
        #expect(footnotes(blocks).first?.blocks == [
            .paragraph([InlineRun(text: "https://example.com", kind: .link(destination: "https://example.com"))]),
        ])
    }

    @Test func readsIndentedContinuationLines() {
        let note = "x[^1]\n\n[^1]: First line\n  second line\n\n  Second paragraph\nAfter"
        let blocks = ReadingModel.blocks(for: note)
        #expect(blocks.dropLast() == [.paragraph([InlineRun(text: "x"), reference(1, "1")]), .paragraph([InlineRun(text: "After")])])
        #expect(footnotes(blocks).first?.blocks == [
            .paragraph([InlineRun(text: "First line"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "second line")]),
            .paragraph([InlineRun(text: "Second paragraph")]),
        ])
    }

    @Test func makesAnInlineFootnoteInPlace() {
        let blocks = ReadingModel.blocks(for: "Text^[inline **bold** [x] note] end")
        #expect(blocks.first == .paragraph([InlineRun(text: "Text"), reference(1, nil), InlineRun(text: " end")]))
        #expect(footnotes(blocks) == [Footnote(number: 1, label: nil, blocks: [
            .paragraph([InlineRun(text: "inline "), InlineRun(text: "bold", style: .bold), InlineRun(text: " [x] note")]),
        ], referenceBlock: 0)])
    }

    @Test func numbersInlineAndLabeledFootnotesTogether() {
        let blocks = ReadingModel.blocks(for: "# Head^[one]\n\n| a[^n] |\n| --- |\n| b |\n\n[^n]: Two.")
        #expect(blocks.first == .heading(level: 1, runs: [InlineRun(text: "Head"), reference(1, nil)]))
        #expect(footnotes(blocks).map(\.number) == [1, 2])
        #expect(footnotes(blocks).map(\.referenceBlock) == [0, 1])
        // Heading links and the outline go by the text without the numbers.
        #expect([InlineRun(text: "Head"), reference(1, nil)].plainText == "Head")
    }

    @Test(arguments: ["x[^nope]", "x[^1]\n\n```\n[^1]: in code\n```", "x[^ 1]\n\n[^ 1]: spaced"])
    func leavesUndefinedReferencesAsText(_ note: String) {
        guard case .paragraph(let runs)? = ReadingModel.blocks(for: note).first else {
            Issue.record("no paragraph")
            return
        }
        #expect(runs.allSatisfy { if case .footnote = $0.kind { false } else { true } })
        #expect(footnotes(ReadingModel.blocks(for: note)).isEmpty)
    }

    @Test func dropsDefinitionsNothingRefersTo() {
        #expect(ReadingModel.blocks(for: "[^1]: Lonely.\n").isEmpty)
    }

    @Test func keepsANestedDefinitionAsText() {
        #expect(ReadingModel.blocks(for: "> [^1]: https://x.com") == [.quote([.paragraph([
            InlineRun(text: "[^1]: "), InlineRun(text: "https://x.com", kind: .link(destination: "https://x.com")),
        ])])])
    }

    @Test func givesTheListTheLineOfTheFirstDefinition() {
        let (blocks, lines) = ReadingModel.blocksWithLines(for: "---\na: 1\n---\nx[^1]\n\n[^1]: y\n\nz")
        #expect(blocks.count == 3)
        #expect(lines == [3, 7, 5])
        #expect(ReadingModel.blockIndex(containingLine: 7, in: "---\na: 1\n---\nx[^1]\n\n[^1]: y\n\nz") == 1)
    }

    @Test func extractsDefinitionsLineByLine() {
        let (text, definitions) = Footnotes.extract(from: "a\r\n[^x]: one\r\n  two\r\n- [^y]: nested\nb")
        #expect(text == "a\r\n\r\n\r\n- \\[^y]: nested\nb")
        #expect(definitions == [FootnoteDefinition(label: "x", text: "one\ntwo", line: 1)])
    }

    @Test func linksRoundTrip() throws {
        let link = FootnoteLink(.definition, label: "nota 1")
        #expect(FootnoteLink(url: try #require(link.url)) == link)
        #expect(FootnoteLink(url: URL(string: "https://x.com")!) == nil)
    }
}
