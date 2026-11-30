import Foundation
import Testing
@testable import VaultKit

@Suite struct CalloutTests {
    @Test(arguments: [("> [!tip] Dica", nil), ("> [!tip]+ Dica", CalloutFold.open), ("> [!TODO]- Pendente", CalloutFold.folded)])
    func editorKeepsTheFoldSign(line: String, fold: CalloutFold?) throws {
        let block = try #require(LivePreview.analyze(line + "\n> corpo").blocks.first)
        #expect(block.kind == .callout(kind: line.contains("TODO") ? "todo" : "tip", fold: fold))
    }

    @Test func editorHidesTheSignWithTheType() {
        let text = "> [!faq]- Pergunta\n> Resposta"
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: 0, length: 0))
        let visible = (0..<(text as NSString).length).filter { index in !hidden.contains { $0.contains(index) } }
        #expect(visible.map { (text as NSString).substring(with: NSRange(location: $0, length: 1)) }.joined() == "Pergunta\nResposta")
    }

    @Test func readingViewKeepsTheFoldSign() {
        let blocks = ReadingModel.blocks(for: "> [!question]- Como?\n> Assim.")
        #expect(blocks == [.callout(Callout(
            kind: "question", title: [InlineRun(text: "Como?")], blocks: [.paragraph([InlineRun(text: "Assim.")])], fold: .folded
        ))])
        guard case .callout(let open) = ReadingModel.blocks(for: "> [!note]+\n> Texto").first else {
            Issue.record("expected a callout")
            return
        }
        #expect(open.fold == .open)
        #expect(open.title.isEmpty)
    }

    /// The frontmatter moves the lines of what's inside a callout, which mustn't lose its sign on the way.
    @Test func aNoteWithFrontmatterKeepsTheSign() {
        let blocks = ReadingModel.blocks(for: "---\ntags: a\n---\n> [!todo]- Hoje\n> - [ ] tarefa")
        guard case .callout(let callout) = blocks.first else {
            Issue.record("expected a callout")
            return
        }
        #expect(callout.fold == .folded)
        guard case .list(let list) = callout.blocks.first else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.first?.line == 4)
    }
}
