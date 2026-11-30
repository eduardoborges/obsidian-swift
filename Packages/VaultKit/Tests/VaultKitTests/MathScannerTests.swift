import Foundation
import Testing
@testable import VaultKit

@Suite struct MathScannerTests {
    private func formulas(_ text: String) -> [String] {
        ParsedNote(text, readsMath: true).math.map(\.source)
    }

    private func kinds(_ text: String) -> [MathSpan.Kind] {
        ParsedNote(text, readsMath: true).math.map(\.kind)
    }

    @Test func findsInlineFormulas() {
        #expect(formulas("Euler: $e^{i\\pi} = -1$.") == ["e^{i\\pi} = -1"])
        #expect(formulas("$a$ and $b$") == ["a", "b"])
        #expect(kinds("$a$") == [.inline])
    }

    @Test func aDollarBeforeASpaceOpensNothing() {
        #expect(formulas("$ x$").isEmpty)
        #expect(formulas("$\tx$").isEmpty)
    }

    @Test func aDollarAfterASpaceClosesNothing() {
        #expect(formulas("$x $").isEmpty)
        // The next one that can close does.
        #expect(formulas("$x $ y$") == ["x $ y"])
    }

    @Test func aDollarBeforeADigitClosesNothing() {
        #expect(formulas("$5 and $10").isEmpty)
        #expect(formulas("(mesmo preço, $2/$10 por 1M)").isEmpty)
        #expect(formulas("(~$84K/ano), abaixo do piso de ~$8,3K/mês do WaaS").isEmpty)
    }

    /// Two daily notes write amounts this way, and Obsidian draws both as formulas.
    @Test func amountsWithReaisReadAsFormulasAsInObsidian() {
        let decision = "- **Decisão** · piso de $100K por ano no WaaS, aceitando abaixo pela empresa certa; as 4 vagas acima entram mesmo assim. O equivalente do pedido CLT de R$ 25 mil é uns $62K"
        #expect(formulas(decision) == ["100K por ano no WaaS, aceitando abaixo pela empresa certa; as 4 vagas acima entram mesmo assim. O equivalente do pedido CLT de R"])
        #expect(formulas("até £85k DOE: uns $113k ou R$ 53 mil por mês") == ["113k ou R"])
    }

    /// A formula stays inside its list item: `$90K` in one item doesn't reach `R$` in the next.
    @Test func aFormulaStaysInItsParagraph() {
        let text = """
        - Reframe (fullstack, $90K a $140K), Corvera ($100K a $220K) e Per Diem ($60K)
        - piso de $100K por ano; o pedido de R$ 25 mil
        """
        #expect(formulas(text) == ["100K por ano; o pedido de R"])
        #expect(formulas("# Title $x\n\ny$ below").isEmpty)
        #expect(formulas("one $x\n\ntwo y$").isEmpty)
    }

    /// cmark ends a setext heading past its underline, over the heading after it, which mustn't find its formula twice.
    @Test func setextHeadingsDontOverlap() {
        let text = "a: 1\nb: 2\n---\nlink $$ x $$\n---\nlast\n---\n"
        #expect(formulas(text) == [" x "])
        #expect(!LivePreview.analyze(text).math.isEmpty)
    }

    @Test func aFormulaCanRunOverTheLinesOfAParagraph() {
        #expect(formulas("a $x +\ny$ b") == ["x +\ny"])
        #expect(formulas("> a $x +\n> y$ b") == ["x +\ny"])
    }

    /// Obsidian reads what starts first. Bold, italics, a strikethrough, a highlight or a link label that starts
    /// before a `$` takes its text, and a formula that opens inside one has to close inside it.
    @Test func whatStartsFirstWins() {
        #expect(formulas("piso de **$100K** por ano ou R$ 500 mil").isEmpty)
        #expect(formulas("*preço $100K* ou R$ 50").isEmpty)
        #expect(formulas("~~a $b~~ c$").isEmpty)
        #expect(formulas("==a $b== c$").isEmpty)
        #expect(formulas("x==a $b== c$").isEmpty)
        #expect(formulas("[a $b](https://x.com) c$").isEmpty)
        #expect(formulas("**$5** and $6x$") == ["6x"])
        #expect(formulas("$a **b$ c**") == ["a **b"])
        #expect(formulas("a $b ~~c$ d~~") == ["b ~~c"])
        // cmark-gfm ends a text node where it starts after a `~~` that closes nothing.
        #expect(formulas("a $b c$ d~~") == ["b c"])
        #expect(formulas("[](https://a.com/$x$) $y$") == ["y"])
        #expect(formulas("**a $x$ b**") == ["x"])
        #expect(formulas("==a $x$ b==") == ["x"])
        #expect(formulas("a ***$x$*** b") == ["x"])
        #expect(formulas("a **b $c\nd** e$").isEmpty)
        #expect(formulas("a [b $c\nd](https://x.com) e$").isEmpty)
        #expect(ReadingModel.blocks(for: "piso de **$100K** por ano ou R$ 500 mil") == [.paragraph([
            InlineRun(text: "piso de "), InlineRun(text: "$100K", style: .bold), InlineRun(text: " por ano ou R$ 500 mil"),
        ])])
    }

    /// cmark-gfm ends a strikethrough over two lines on the first one, and after a tab gives it an empty range.
    @Test(.timeLimit(.minutes(1)))
    func aStrikethroughOverTwoLines() {
        #expect(formulas("a ~~b $c\n-~~ d$").isEmpty)
        #expect(formulas("a \t~~b $c\n-~~ d$").isEmpty)
        #expect(formulas("a \t~~b $c# H $xh$\n-~~ d$") == ["c# H $xh"])
    }

    /// The first round reads `    $$` in the list item as a block over the last line. The second has no list, since
    /// `1. $$` closes the top block, and its parse still has the last line masked, so it has no strikethrough there.
    @Test func aFormulaReadFromAMaskedLineWaitsForTheRealParse() {
        #expect(formulas("$$\n1. $$\n\n    $$\na ~~b $c~~ d$\n") == ["1."])
    }

    /// Obsidian strikes through only with `~~`.
    @Test func aSingleTildeStrikesNothing() {
        #expect(formulas("a ~b $c~ d$") == ["c~ d"])
        #expect(formulas("a ~b $c\nd~ e$") == ["c\nd~ e"])
    }

    /// Obsidian reads a line that starts with `%%` as a comment that ends the paragraph before it.
    @Test func aCommentThatStartsALineEndsTheParagraph() {
        #expect(formulas("p $x\n%% alt\ny$ z %%").isEmpty)
        #expect(formulas("> p $x\n> %% alt\n> y$ z %%").isEmpty)
        #expect(formulas("- p $x\n  %% alt\n  y$ z %%").isEmpty)
        #expect(formulas("p $x\n    %% alt\ny$ z %%").count == 1)
        #expect(formulas("p $x %%\nalt %% y$") == ["x %%\nalt %% y"])
        // A formula over the comment and a block inside it no longer take turns from one parse to the next.
        #expect(formulas("a $x\n%% b\n$$c\n\n%% d $$\n\ne $$f$$") == ["f"])
    }

    /// A bare URL runs to the next space, `$` and all, as OData and Microsoft Graph queries write them.
    @Test func aDollarInABareURLIsPartOfIt() {
        let text = "See https://graph.microsoft.com/v1.0/users?$select=id&$top=5 for details"
        let url = "https://graph.microsoft.com/v1.0/users?$select=id&$top=5"
        #expect(formulas(text).isEmpty)
        #expect(ReadingModel.blocks(for: text) == [.paragraph([
            InlineRun(text: "See "), InlineRun(text: url, kind: .link(destination: url)), InlineRun(text: " for details"),
        ])])
        #expect(formulas("https://example.com/a$b$c done").isEmpty)
        #expect(formulas("www.example.com/$a$b ok").isEmpty)
        #expect(formulas("$x$ https://a.com/$y$") == ["x"])
    }

    @Test func aBackslashKeepsADollarFromOpeningOrClosing() {
        #expect(formulas("\\$5 and 10$").isEmpty)
        #expect(formulas("$a\\$b$") == ["a\\$b"])
        #expect(formulas("\\\\$x$") == ["x"])
    }

    @Test func dollarsInCodeAreText() {
        #expect(formulas("`$x$` and $y$") == ["y"])
        #expect(formulas("```\n$x$\n$$\ny\n$$\n```\n").isEmpty)
        #expect(formulas("    $x$ indented code").isEmpty)
        #expect(formulas("<span title=\"$x$\">a</span>").isEmpty)
    }

    @Test func dollarsInLinksAndCommentsAreText() {
        #expect(formulas("[[Note $x$]]").isEmpty)
        #expect(formulas("[label](https://a.com/$x$)").isEmpty)
        #expect(formulas("<https://a.com/$x$>").isEmpty)
        #expect(formulas("[$x$](https://a.com)") == ["x"])
        #expect(formulas("%%$x$%%").isEmpty)
        #expect(formulas("%%\n$$\nx\n$$\n%%").isEmpty)
    }

    @Test func aFormulaHidesPercentSignsFromComments() {
        let note = ParsedNote("$a %% b$ c %% d", readsMath: true)
        #expect(note.math.map(\.source) == ["a %% b"])
        #expect(note.comments().isEmpty)
    }

    /// As in Obsidian, the comment goes from the first `%%` outside a formula, and a formula inside it is text.
    @Test func commentsAndFormulasNeverOverlap() {
        let text = "$a %%b$ c %% $d$ e %%"
        let note = ParsedNote(text, readsMath: true)
        #expect(note.math.map(\.source) == ["a %%b"])
        #expect(note.comments().map { String(text[$0]) } == ["%% $d$ e %%"])
        #expect(ReadingModel.blocks(for: text) == [.paragraph([
            InlineRun(text: "a %%b", kind: .math(isDisplay: false)),
            InlineRun(text: " c"),
        ])])
        #expect(formulas("$x %% y$ $z$ %%") == ["x %% y", "z"])
    }

    /// Obsidian reads a `$$` block before fences, comments and HTML, so a line in it that would open one hides
    /// nothing after the block.
    @Test func markdownInABlockEndsWithIt() {
        for opener in ["%% alt form", "```", "~~~ a", "<!--"] {
            let text = "$$\n\(opener)\nx = y\n$$\nAfter $z$ here\n"
            #expect(formulas(text) == ["\(opener)\nx = y", "z"], "\(opener)")
            #expect(ReadingModel.blocks(for: text) == [
                .math("\(opener)\nx = y"),
                .paragraph([InlineRun(text: "After "), InlineRun(text: "z", kind: .math(isDisplay: false)), InlineRun(text: " here")]),
            ], "\(opener)")
        }
    }

    @Test func doubleDollarsDisplayAFormula() {
        #expect(formulas("$$x^2$$") == ["x^2"])
        #expect(kinds("$$x^2$$") == [.display])
        #expect(kinds("Before $$ x $$ after") == [.display])
        #expect(formulas("$$a\nb$$") == ["a\nb"])
    }

    @Test func findsBlocks() {
        let text = "Intro\n$$\n\\begin{aligned}\na &= b \\\\\nc &= d\n\\end{aligned}\n$$\nAfter"
        #expect(formulas(text) == ["\\begin{aligned}\na &= b \\\\\nc &= d\n\\end{aligned}"])
        #expect(kinds(text) == [.block])
        #expect(formulas("$$ x = 1\ny = 2 $$") == ["x = 1\ny = 2"])
        #expect(formulas("$$$\na\n$$\nb\n$$$") == ["a\n$$\nb"])
    }

    @Test func aBlockKeepsMarkdownAsTeX() {
        let text = "$$\na_1\n\n- b\n# c\n```\n$$\nafter *it*"
        #expect(formulas(text) == ["a_1\n\n- b\n# c\n```"])
        let blocks = ReadingModel.blocks(for: text)
        #expect(blocks == [.math("a_1\n\n- b\n# c\n```"), .paragraph([InlineRun(text: "after "), InlineRun(text: "it", style: .italic)])])
    }

    @Test func aBlockNothingClosesRunsToTheEnd() {
        let note = ParsedNote("$$\na\n\nb", readsMath: true)
        #expect(note.math.map(\.source) == ["a\n\nb"])
        #expect(note.math.first?.isClosed == false)
        #expect(ReadingModel.blocks(for: "$$\na\n\nb") == [.math("a\n\nb")])
    }

    @Test func aLineWithAnotherDollarOpensNoBlock() {
        // It reads as `$$…$$` in a paragraph instead.
        #expect(kinds("$$ x $ y\n$$") == [.display])
        // At the end of the note, `$$` has no line to open.
        #expect(formulas("text\n$$").isEmpty)
    }

    @Test func blocksSitInQuotesAndListItems() {
        #expect(ReadingModel.blocks(for: "> $$\n> x\n> $$\n") == [.quote([.math("x")])])
        let list = ReadingModel.blocks(for: "- item\n  $$\n  y\n  $$\n- next")
        guard case .list(let items) = list.first else {
            Issue.record("no list: \(list)")
            return
        }
        #expect(items.items.first?.blocks == [.paragraph([InlineRun(text: "item")]), .math("y")])
    }

    /// As in Obsidian, which reads a block from its container's text alone, a block that nothing closes ends with
    /// its quote, callout or list item instead of turning the rest of the note into TeX.
    @Test func aBlockEndsWithItsContainer() {
        let callout = "> [!tip] Formula\n> $$\n> E = mc^2\n> $\n\n## Next section\n\nText with [[Link]]\n"
        #expect(formulas(callout) == ["E = mc^2\n$"])
        #expect(ReadingModel.blocks(for: callout).dropFirst().first == .heading(level: 2, runs: [InlineRun(text: "Next section")]))
        let block = LivePreview.analyze(callout).math.first
        #expect(block.map { (callout as NSString).substring(with: $0.range) } == "$$\n> E = mc^2\n> $")
        #expect(formulas("> $$\n> x\n\n# Heading\n\ntext after") == ["x"])
        #expect(formulas("- $$\n  x\n\n# Heading\n\ntext") == ["x"])
        #expect(formulas("- a\n- $$\n  x\n- b") == ["x"])
        // A `$$` on the last line of its container has no line to open.
        #expect(formulas("> a\n> $$\n\nb\n").isEmpty)
    }

    /// The lines of a block can leave out the marks of its list item or quote. Reading view keeps them all in it.
    @Test func lazyLinesStayInTheBlocksContainer() {
        let list = ReadingModel.blocks(for: "1. $$\nx^2\n$$\n2. next\n\nLater $z$\n")
        guard case .list(let items) = list.first else {
            Issue.record("no list: \(list)")
            return
        }
        #expect(items.items.map(\.blocks) == [[.math("x^2")], [.paragraph([InlineRun(text: "next")])]])
        #expect(list.dropFirst().first == .paragraph([InlineRun(text: "Later "), InlineRun(text: "z", kind: .math(isDisplay: false))]))
        #expect(ReadingModel.blocks(for: "> $$\nx\n$$\nafter\n") == [.quote([.math("x")]), .paragraph([InlineRun(text: "after")])])
        #expect(ReadingModel.blocks(for: "- $$\nx\n$$\n\nafter $y$\n").last == .paragraph([
            InlineRun(text: "after "), InlineRun(text: "y", kind: .math(isDisplay: false)),
        ]))
    }

    /// Indented four columns past a paragraph's text, `$$` carries on the paragraph, as indented code would, so it's
    /// `$$…$$` in the paragraph.
    @Test func anIndentedBlockUnderAParagraphIsDisplayedInIt() {
        let text = "Some text\n    $$\n    x\n    $$\nafter $y$\n"
        #expect(kinds(text) == [.display, .inline])
        #expect(ReadingModel.blocks(for: text) == [
            .paragraph([InlineRun(text: "Some text")]),
            .math("\nx\n"),
            .paragraph([InlineRun(text: "after "), InlineRun(text: "y", kind: .math(isDisplay: false))]),
        ])
        #expect(kinds("Text\n   $$\n   x\n   $$\n") == [.block])
        #expect(kinds("- item\n    $$\n    x\n    $$\n") == [.block])
    }

    /// cmark-gfm misplaces what's on a list item's lazy lines, on the lines after a task's checkbox, and on a
    /// paragraph's indented lines, so a formula could cross a blank line or go missing.
    @Test func formulasOnLazyAndIndentedLines() {
        let task = "- [ ] pagar\nconta de $50\n\nR$ 30 já pagos\n"
        #expect(formulas(task).isEmpty)
        #expect(ReadingModel.blocks(for: task).last == .paragraph([InlineRun(text: "R$ 30 já pagos")]))
        #expect(formulas("- [ ] a\nb $x\n\n$y$ z\n") == ["y"])
        #expect(formulas("- [ ] a\nlazy $x$\n") == ["x"])
        #expect(formulas("- [ ] a\n  next $x$\n") == ["x"])
        #expect(formulas("- a\n - b\nlazy `$c$` $x$\n") == ["x"])
        #expect(formulas("> $$\nx\n$$\nafter $y$\n") == ["x", "y"])
        #expect(ReadingModel.blocks(for: "Text:\n\t$$\n\tE = mc^2\n\t$$\n") == [.paragraph([InlineRun(text: "Text:")]), .math("\nE = mc^2\n")])
    }

    /// Obsidian finds blocks before code spans, so a block splits a code span that runs over it.
    @Test func aBlockSplitsACodeSpan() {
        #expect(ReadingModel.blocks(for: "`a\n$$\nb\n$$\nc`") == [
            .paragraph([InlineRun(text: "`a")]), .math("b"), .paragraph([InlineRun(text: "c`")]),
        ])
    }

    @Test func aBlockInAQuoteInAListItem() {
        let blocks = ReadingModel.blocks(for: "- > $$\n  > x\n  > $$\n")
        guard case .list(let items) = blocks.first else {
            Issue.record("no list: \(blocks)")
            return
        }
        #expect(items.items.first?.blocks == [.quote([.math("x")])])
        #expect(formulas("- > a $x +\n  > y$ b") == ["x +\ny"])
    }

    @Test func readingViewKeepsTheMarkdownInsideFormulasAsTeX() {
        let blocks = ReadingModel.blocks(for: "$a_1 * b_2$ and *c* with $x_1$")
        #expect(blocks == [.paragraph([
            InlineRun(text: "a_1 * b_2", kind: .math(isDisplay: false)),
            InlineRun(text: " and "),
            InlineRun(text: "c", style: .italic),
            InlineRun(text: " with "),
            InlineRun(text: "x_1", kind: .math(isDisplay: false)),
        ])])
    }

    @Test func aFormulaOverTwoLinesIsOneRun() {
        #expect(ReadingModel.blocks(for: "a $x\ny$ b") == [.paragraph([
            InlineRun(text: "a "),
            InlineRun(text: "x\ny", kind: .math(isDisplay: false)),
            InlineRun(text: " b"),
        ])])
    }

    @Test func displayedFormulasInAParagraphBecomeBlocks() {
        #expect(ReadingModel.blocks(for: "Before $$x$$ after") == [
            .paragraph([InlineRun(text: "Before")]),
            .math("x"),
            .paragraph([InlineRun(text: "after")]),
        ])
        #expect(ReadingModel.blocks(for: "$$E = mc^2$$") == [.math("E = mc^2")])
    }

    @Test func formulasKeepLineNumbersForScrolling() {
        let note = "# A\n\n$$\nx\n\ny\n$$\n\n# B\n\ntext $a\nb$ c\n\n# C"
        #expect(ReadingModel.blockIndex(containingLine: 8, in: note) == 2)
        #expect(ReadingModel.blockIndex(containingLine: 14, in: note) == 4)
    }

    @Test func formulasMixWithComments() {
        #expect(ReadingModel.blocks(for: "%%hidden $x$%% shown $y$ %%gone%%") == [.paragraph([
            InlineRun(text: "shown "),
            InlineRun(text: "y", kind: .math(isDisplay: false)),
        ])])
    }

    @Test func formulasInTablesAndLinks() {
        let table = ReadingModel.blocks(for: "| $a$ | b |\n| --- | --- |\n| $c\\|d$ | e |")
        guard case .table(let found) = table.first else {
            Issue.record("no table: \(table)")
            return
        }
        #expect(found.header[0] == [InlineRun(text: "a", kind: .math(isDisplay: false))])
        #expect(ReadingModel.blocks(for: "[$x$ y](https://a.com)") == [.paragraph([InlineRun(text: "$x$ y", kind: .link(destination: "https://a.com"))])])
    }

    /// cmark-gfm splits a paragraph off above a table header, and the positions in that paragraph and in the
    /// header point at the wrong text, or before the start of a line.
    @Test func aParagraphSplitOffAboveATableIsSafe() {
        let notes = [
            "Line one $5\n`code`\n| a | b |\n| --- | --- |\n| 1 | 2 |\n",
            "no dollar here\n`code`\n| a |\n|---|\n\nlater: $5\n",
            "# Orçamento\n\nGastos do mês em R$\n`fixos` abaixo\n| item | valor |\n|---|---|\n| aluguel | 1000 |\n",
            "intro\n\nLine $5\n`code`\n| $a$ | b |\n|---|---|\n| $c$ | d |\n",
        ]
        for text in notes {
            _ = ReadingModel.blocks(for: text)
            _ = LivePreview.analyze(text)
        }
        #expect(formulas(notes[3]) == ["c"])
    }

    @Test func typingATableUnderAParagraphIsSafe() {
        let text = NSMutableString(string: "Total $5\n`npm i` first\n| a |\n|---")
        let tracker = LivePreviewTracker(text)
        text.insert("|", at: 31)
        tracker.update(text, after: .init(range: NSRange(location: 31, length: 1), changeInLength: 1))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    @Test func aNoteWithoutFormulasParsesAsBefore() {
        #expect(ReadingModel.blocks(for: "Costs $5 and $3, **bold**") == [.paragraph([
            InlineRun(text: "Costs $5 and $3, "),
            InlineRun(text: "bold", style: .bold),
        ])])
    }

    @Test func maskingKeepsUTF8LengthsAndLines() {
        let text = "é $á_1\nb$ ç\n> $$\n> x\n> $$"
        let note = ParsedNote(text, readsMath: true)
        let masked = MathScanner.masking(note.math, in: text)
        #expect(masked.utf8.count == text.utf8.count)
        #expect(masked.split(separator: "\n", omittingEmptySubsequences: false).count == text.split(separator: "\n", omittingEmptySubsequences: false).count)
        #expect(!masked.contains("$"))
    }
}
