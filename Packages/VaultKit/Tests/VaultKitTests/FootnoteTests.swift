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

    @Test func matchesLabelsWhateverTheirCase() {
        let blocks = ReadingModel.blocks(for: "Text[^A] and[^a]\n\n[^a]: def\n")
        #expect(blocks.first == .paragraph([InlineRun(text: "Text"), reference(1, "A"), InlineRun(text: " and"), reference(1, "a")]))
        #expect(footnotes(blocks).map(\.blocks) == [[.paragraph([InlineRun(text: "def")])]])
    }

    @Test func takesTheLastDefinitionOfALabel() {
        let blocks = ReadingModel.blocks(for: "x[^1]\n\n[^1]: first\n[^1]: second")
        #expect(footnotes(blocks).map(\.blocks) == [[.paragraph([InlineRun(text: "second")])]])
        let text = "x[^1]\n\n[^1]: first\n[^N]: second\nx[^n]"
        let nsText = text as NSString
        #expect(Footnotes.target(of: FootnoteLink(.definition, label: "n"), in: text) == nsText.range(of: "[^N]"))
        #expect(Footnotes.target(of: FootnoteLink(.reference, label: "N"), in: text) == nsText.range(of: "[^n]"))
    }

    @Test func leavesFootnotesAsWrittenForTheEditorsTables() {
        let table = "| a |\n| - |\n| x^[note] y[^1] |\n\n[^1]: d"
        #expect(ReadingModel.blocks(for: table, readsFootnotes: false).first
            == .table(TableBlock(alignments: [.leading], header: [[InlineRun(text: "a")]], rows: [[[InlineRun(text: "x^[note] y[^1]")]]])))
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

    private func code(in blocks: [Block]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .code(_, let code): [code]
            case .quote(let blocks): self.code(in: blocks)
            case .callout(let callout): self.code(in: callout.blocks)
            case .list(let list): list.items.flatMap { self.code(in: $0.blocks) }
            default: []
            }
        }
    }

    @Test(arguments: [
        "> ```\n> [^1]: code\n> ```", "> [!note]\n> ```\n> [^1]: code\n> ```", "Text\n\n    [^1]: code",
        "10. Step\n    ```\n    [^1]: code\n    ```", "x[^1]\n\n```\n[^1]: code\n```",
    ])
    func leavesDefinitionsInCodeAsWritten(_ note: String) {
        #expect(code(in: ReadingModel.blocks(for: note)) == ["[^1]: code"])
    }

    @Test func skipsADefinitionInAComment() {
        let blocks = ReadingModel.blocks(for: "Text[^1]\n\n%%\n[^1]: secret\n%%\n")
        #expect(blocks == [.paragraph([InlineRun(text: "Text[^1]")])])
    }

    private func tasks(in blocks: [Block]) -> [ListBlock.Item] {
        blocks.flatMap { block -> [ListBlock.Item] in
            guard case .list(let list) = block else { return [] }
            return list.items.filter { $0.isDone != nil }
        }
    }

    @Test func givesATaskInAFootnoteItsLineInTheNote() throws {
        let note = "---\na: 1\n---\n- [ ] Pay rent\nSee[^1]\n\n[^1]: Steps\n    - [ ] Check receipt\n"
        let footnote = try #require(footnotes(ReadingModel.blocks(for: note)).first)
        let task = try #require(tasks(in: footnote.blocks).first)
        #expect(task.line == 7)
        let edit = try #require(EditingRules.toggleTask(in: note, line: 7))
        #expect((note as NSString).replacingCharacters(in: edit.range, with: edit.replacement).contains("- [x] Check receipt"))
    }

    @Test func leavesATaskOnTheLabelsLineWithoutALine() {
        let blocks = ReadingModel.blocks(for: "- [ ] Pay rent\nSee[^1]\n\n[^1]: - [ ] Check receipt\n")
        #expect(tasks(in: footnotes(blocks).first?.blocks ?? []).map(\.line) == [nil])
    }

    @Test func readsFormulasAndCommentsInADefinition() {
        let blocks = ReadingModel.blocks(for: "x[^1]\n\n[^1]: $a_1 * b_2 * c$ and %%hidden%%")
        #expect(footnotes(blocks).first?.blocks == ReadingModel.blocks(for: "$a_1 * b_2 * c$ and %%hidden%%"))
        guard case .paragraph(let runs)? = footnotes(blocks).first?.blocks.first else {
            Issue.record("no paragraph")
            return
        }
        #expect(runs.first == InlineRun(text: "a_1 * b_2 * c", kind: .math(isDisplay: false)))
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

struct EditorFootnoteTests {
    private func labels(_ text: String) -> [String] {
        let nsText = text as NSString
        return SyntaxHighlighter.spans(in: text).filter { $0.role == .footnote }.map { nsText.substring(with: $0.range) }
    }

    @Test func stylesReferencesAndDefinitionLabels() {
        let text = "A[^1] and [^note], `[^code]`.\n\n[^1]: https://example.com\n[^note]: Named."
        #expect(labels(text) == ["[^1]", "[^note]", "[^1]", "[^note]"])
        let links = LivePreview.analyze(text).links.compactMap { link -> FootnoteLink? in
            if case .footnote(let footnote) = link.target { footnote } else { nil }
        }
        #expect(links == [
            FootnoteLink(.definition, label: "1"), FootnoteLink(.definition, label: "note"),
            FootnoteLink(.reference, label: "1"), FootnoteLink(.reference, label: "note"),
        ])
    }

    @Test func leavesAReferenceNothingDefinesAsText() {
        let text = "Ref[^nada], [^r] and [^R].\n\n[^r]: Defined."
        #expect(labels(text) == ["[^r]", "[^R]", "[^r]"])
        let links = LivePreview.analyze(text).links.compactMap { link -> FootnoteLink? in
            if case .footnote(let footnote) = link.target { footnote } else { nil }
        }
        #expect(links == [FootnoteLink(.definition, label: "r"), FootnoteLink(.definition, label: "R"), FootnoteLink(.reference, label: "r")])
        // A definition in code or a comment defines nothing.
        #expect(labels("Ref[^1] and [^2].\n\n```\n[^1]: example\n```\n\n%%\n[^2]: hidden\n%%").isEmpty)
    }

    @Test func keepsAURLDefinitionFromTurningReferencesIntoLinks() {
        let preview = LivePreview.analyze("See [^1].\n\n[^1]: https://example.com")
        #expect(!preview.links.contains { $0.target == .markdown("https://example.com") && $0.range.location < 10 })
        #expect(preview.hidden.isEmpty)
    }

    @Test func neutralizesEveryDefinitionThatOpensALine() {
        #expect(Footnotes.neutralizingDefinitions(in: "[^1]: a\n> - [ ] [^b]: c\ny [^1]: d\n```\n[^2]: e\n```")
            == "\\^1]: a\n> - [ ] \\^b]: c\ny [^1]: d\n```\n\\^2]: e\n```")
        #expect(Footnotes.neutralizingDefinitions(in: "a\r\n[^1]: b") == "a\r\n\\^1]: b")
    }

    @Test func findsWhereAClickGoes() {
        let text = "Intro [^a] and [^a] again.\n\n[^a]: The note."
        let nsText = text as NSString
        #expect(Footnotes.target(of: FootnoteLink(.definition, label: "a"), in: text) == nsText.range(of: "[^a]:").shifted(length: -1))
        #expect(Footnotes.target(of: FootnoteLink(.reference, label: "a"), in: text) == nsText.range(of: "[^a]"))
        #expect(Footnotes.target(of: FootnoteLink(.definition, label: "b"), in: text) == nil)
    }

    @Test func passesOverAnEscapedReference() {
        let text = "y\\[^1] z[^1]\n\n[^1]: d"
        let nsText = text as NSString
        #expect(Footnotes.target(of: FootnoteLink(.reference, label: "1"), in: text) == nsText.range(of: "z[^1]").shifted(location: 1))
    }

    @Test func passesOverAnExampleInCode() {
        let text = "```\n[^1]: example in code\n```\n\nReal[^1]\n\n[^1]: real def\n"
        let nsText = text as NSString
        #expect(Footnotes.target(of: FootnoteLink(.definition, label: "1"), in: text) == nsText.range(of: "[^1]: real").shifted(length: -6))
    }
}

private extension NSRange {
    func shifted(length delta: Int) -> NSRange {
        NSRange(location: location, length: length + delta)
    }

    func shifted(location delta: Int) -> NSRange {
        NSRange(location: location + delta, length: length - delta)
    }
}
