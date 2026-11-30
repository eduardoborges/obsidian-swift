import Foundation
import Testing
@testable import VaultKit

@Suite struct FoldRangesTests {
    /// Each fold as its header's text and the text it hides.
    func folds(_ text: String, kinds: FoldRanges.Kinds = .all) -> [String] {
        let nsText = text as NSString
        return FoldRanges(text, kinds: kinds).folds.map { fold in
            let header = nsText.substring(with: fold.header).trimmingCharacters(in: .newlines)
            return "\(header) → \(nsText.substring(with: fold.body).debugDescription)"
        }
    }

    @Test func aHeadingFoldsUpToTheNextOfTheSameOrHigherLevel() {
        let text = "# Dia\nabertura\n## Manhã\ncafé\n### Treino\ncorrida\n\n## Tarde\nreunião\n# Outro dia\nfim\n"
        #expect(folds(text) == [
            #"# Dia → "abertura\n## Manhã\ncafé\n### Treino\ncorrida\n\n## Tarde\nreunião\n""#,
            #"## Manhã → "café\n### Treino\ncorrida\n""#,
            #"### Treino → "corrida\n""#,
            #"## Tarde → "reunião\n""#,
            #"# Outro dia → "fim\n""#,
        ])
    }

    @Test func blankLinesAtTheEndOfASectionStayInSight() {
        #expect(folds("## A\nx\n\n\n## B\n\n\n") == [#"## A → "x\n""#])
    }

    @Test func aHeadingWithNothingUnderItDoesNotFold() {
        #expect(folds("## Vazio\n\n## Cheio\ntexto") == [#"## Cheio → "texto""#])
        #expect(folds("# Só o título") == [])
    }

    /// At the end of the note the section runs to the last character, which has no line break after it.
    @Test func theLastSectionRunsToTheEndOfTheNote() {
        #expect(folds("intro\n## Fim\nlinha 1\nlinha 2") == [#"## Fim → "linha 1\nlinha 2""#])
    }

    @Test func aListItemFoldsItsChildren() {
        let text = "- pai\n\t- filho\n\t\t- neto\n\t- filha\n- tio\n  continua\n- só\n"
        #expect(folds(text) == [
            #"- pai → "\t- filho\n\t\t- neto\n\t- filha\n""#,
            #"\#t- filho → "\t\t- neto\n""#,
            #"- tio → "  continua\n""#,
        ])
    }

    @Test func aListItemKeepsBlankLinesBetweenItsChildren() {
        let text = "1. um\n\n   - dentro\n\n   mais\n\n2. dois\n"
        #expect(folds(text) == [#"1. um → "\n   - dentro\n\n   mais\n""#])
    }

    @Test func tasksFoldTheirSubtasks() {
        #expect(folds("- [ ] tarefa\n  - [x] parte\nfora") == [#"- [ ] tarefa → "  - [x] parte\n""#])
    }

    @Test func aHeadingInsideAListItemIsNotASection() {
        let text = "## Seção\n- item\n  # dentro\n  texto\nfim"
        #expect(folds(text, kinds: .headings) == [#"## Seção → "- item\n  # dentro\n  texto\nfim""#])
    }

    @Test func headingsInCodeAndQuotesDoNotFold() {
        let text = "```\n# não\n```\n> # nem\n> aqui\n- # nem\n  isto\n"
        #expect(folds(text, kinds: .headings) == [])
    }

    @Test func aSetextHeadingEndsASectionWithoutFolding() {
        let text = "## A\num\n\nTítulo\n===\ndois\n"
        #expect(folds(text) == [#"## A → "um\n""#])
    }

    /// Text that starts with a digit or a `*` without being a list marker can still be a setext heading.
    @Test func aSetextHeadingThatStartsLikeAListItemEndsASection() {
        #expect(folds("## A\nx\n\n2026 plan\n---\ny\n") == [#"## A → "x\n""#])
        #expect(folds("## A\nx\n\n*Nota*\n---\ny\n") == [#"## A → "x\n""#])
        #expect(folds("## A\nx\n\n+1 ideia\n===\ny\n") == [#"## A → "x\n""#])
    }

    @Test func listsInQuotesDoNotFold() {
        #expect(folds("> - a\n>   - b\n") == [])
    }

    @Test func calloutsWithASignFoldTheirBody() {
        let text = "> [!tip]- Dica\n> corpo\n> mais\n\n> [!note] Fixo\n> corpo\n\n> [!info]+\n> aberto\n"
        #expect(FoldRanges(text).folds.map(\.kind) == [.callout(startsFolded: true), .callout(startsFolded: false)])
        #expect(folds(text) == [#"> [!tip]- Dica → "> corpo\n> mais\n""#, #"> [!info]+ → "> aberto\n""#])
        #expect(folds("> [!tip]- Só o título\n") == [])
    }

    @Test func theSettingsLeaveOutHeadingsOrLists() {
        let text = "## A\n- a\n  - b\n"
        #expect(folds(text, kinds: FoldRanges.Kinds(foldHeading: false, foldIndent: true)) == [#"- a → "  - b\n""#])
        #expect(folds(text, kinds: FoldRanges.Kinds(foldHeading: true, foldIndent: false)) == [#"## A → "- a\n  - b\n""#])
    }

    @Test func findsTheFoldOnALineAndTheInnermostAroundIt() throws {
        let text = "# A\n## B\n- x\n  - y\n"
        let ranges = FoldRanges(text)
        let nsText = text as NSString
        #expect(ranges.fold(onLineAt: nsText.range(of: "B").location)?.kind == .heading(level: 2))
        #expect(ranges.fold(onLineAt: nsText.range(of: "y").location) == nil)
        let inner = try #require(ranges.innermostFold(containing: nsText.range(of: "y").location))
        #expect(inner.kind == .listItem)
        #expect(ranges.innermostFold(containing: 1)?.kind == .heading(level: 1))
    }

    @Test func worksWithCRLFLineBreaks() {
        #expect(folds("## A\r\nx\r\n\r\n## B\r\n") == [#"## A → "x\r\n""#])
    }

    /// While an accent is being composed the editor's analysis still has the text from before, whose blocks can
    /// reach past the end of the shorter text now there.
    @Test func blocksPastTheEndOfTheTextAreLeftOut() {
        let before = "# Dia\nabertura\n## Notas\n- a\n  - b\n> [!tip]- Dica\n> corpo\n" as NSString
        let tracker = LivePreviewTracker(before)
        let stale = tracker.blocks(in: NSRange(location: 0, length: tracker.length))
        let during = before.replacingCharacters(in: NSRange(location: before.range(of: "Notas").location, length: before.length - before.range(of: "Notas").location), with: "´") as NSString
        #expect(FoldRanges(during, blocks: stale).folds.allSatisfy { NSMaxRange($0.body) <= during.length })
        #expect(FoldRanges(during, blocks: stale, kinds: .callouts).folds.isEmpty)
    }

    /// The sample vault's note on folding, where every fold has to find the block its chevron goes by, nested
    /// callouts included.
    @Test func everyFoldFindsTheBlockThatStartsIt() throws {
        let text = try String(contentsOf: sampleVault.appending(path: "Dobras e callouts.md"), encoding: .utf8) as NSString
        let tracker = LivePreviewTracker(text)
        let ranges = FoldRanges(text, blocks: tracker.blocks(in: NSRange(location: 0, length: tracker.length)))
        #expect(ranges.folds.count == 9)
        for fold in ranges.folds {
            let block = fold.startBlock(in: tracker.blocks(in: fold.header))
            #expect(block != nil, "\(text.substring(with: fold.header).debugDescription)")
        }
        let nested = try #require(ranges.folds.last { $0.isCallout })
        #expect(text.substring(with: nested.header) == "> > [!todo]- Por dentro\n")
    }
}
