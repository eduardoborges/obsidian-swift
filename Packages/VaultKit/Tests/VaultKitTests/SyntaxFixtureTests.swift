import Foundation
import Testing
@testable import VaultKit

/// The sample vault's note that shows the smaller pieces of Obsidian's syntax.
struct SyntaxFixtureTests {
    private let note: String

    init() throws {
        note = try String(contentsOf: sampleVault.appending(path: "Sintaxe.md"), encoding: .utf8)
    }

    @Test func readsAsReadingViewShowsIt() {
        let blocks = ReadingModel.blocks(for: note)
        let runs = blocks.flatMap { block -> [InlineRun] in
            switch block {
            case .heading(_, let runs), .paragraph(let runs): runs
            default: []
            }
        }
        #expect(Set(runs.compactMap(\.highlight)) == Set(HighlightColor.allCases))
        #expect(blocks.contains(.heading(level: 2, runs: [InlineRun(text: "Título com sublinhado")])))
        #expect(runs.compactMap { if case .tag(let name) = $0.kind { name } else { nil } } == ["café", "🚀lançamento"])
        #expect(!runs.contains { if case .wikiLink = $0.kind { true } else { false } })
        #expect(!runs.contains { $0.text.contains("<!--") || $0.text.contains("comentário some") })
        #expect(blocks.contains(.code(language: "swift", code: "struct Nota: Identifiable {\n    let id = UUID()\n    var título: String // um comentário\n}")))
        #expect(blocks.contains { if case .details(let summary, _, false) = $0 { summary.plainText == "Clique para abrir" } else { false } })
        #expect(blocks.contains(.html("<script>alert(\"isto nunca roda\")</script>\n")))
        guard case .footnotes(let footnotes)? = blocks.last else {
            Issue.record("No footnotes at the end")
            return
        }
        #expect(footnotes.map(\.number) == [1, 2, 3])
        #expect(footnotes.map(\.label) == ["1", "ideia", nil])
    }

    @Test func showsTheEditorsStyles() {
        let preview = LivePreview.analyze(note)
        let footnoteLinks = preview.links.filter { if case .footnote = $0.target { true } else { false } }
        // Two references and the labels of their two definitions.
        #expect(footnoteLinks.count == 4)
        #expect(!preview.links.contains { $0.target == .markdown("https://help.obsidian.md/syntax") && $0.range.location < 200 })
    }
}
