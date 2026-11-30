import Testing
@testable import VaultKit

/// Obsidian's Strict line breaks: a single line break shows as a space in reading view, and the blocks stay the
/// same.
@Suite struct StrictLineBreaksTests {
    private let softBreak = InlineRun(text: " ", kind: .lineBreak)

    @Test func joinsTheLinesOfAParagraph() {
        #expect(ReadingModel.blocks(for: "linha um\nlinha dois", strictLineBreaks: true) == [.paragraph([
            InlineRun(text: "linha um"), softBreak, InlineRun(text: "linha dois"),
        ])])
        #expect(ReadingModel.blocks(for: "linha um\nlinha dois") == [.paragraph([
            InlineRun(text: "linha um"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "linha dois"),
        ])])
    }

    @Test func keepsAHardBreak() {
        let blocks = ReadingModel.blocks(for: "dois espaços  \nbarra\\\nfim", strictLineBreaks: true)
        #expect(blocks == [.paragraph([
            InlineRun(text: "dois espaços"), InlineRun(text: "\n", kind: .lineBreak),
            InlineRun(text: "barra"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "fim"),
        ])])
    }

    @Test func keepsACalloutsTitleApartFromItsBody() {
        let blocks = ReadingModel.blocks(for: "> [!note] Título\n> corpo\n> segue", strictLineBreaks: true)
        #expect(blocks == [.callout(Callout(kind: "note", title: [InlineRun(text: "Título")], blocks: [
            .paragraph([InlineRun(text: "corpo"), softBreak, InlineRun(text: "segue")]),
        ], line: 0))])
    }

    @Test func keepsTheBlockIDOfTheLastLine() {
        #expect(ReadingModel.blocks(for: "linha um\nlinha dois ^id", strictLineBreaks: true) == [.anchored(id: "id", block: .paragraph([
            InlineRun(text: "linha um"), softBreak, InlineRun(text: "linha dois"),
        ]))])
    }
}
