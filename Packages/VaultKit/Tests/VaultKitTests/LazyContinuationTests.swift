import Foundation
import Markdown
import Testing
@testable import VaultKit

/// A line right under a list item or a quote, with no blank line between them, carries on the paragraph above it.
@Suite struct LazyContinuationTests {
    func visibleAway(_ text: String) -> String {
        let hidden = LivePreview.analyze(text).hidden.map(\.range)
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    @Test(arguments: [
        ("- item\nlazy **bold** e [[Bem-vindo]] fim", "lazy bold e Bem-vindo fim"),
        ("> q\nlazy **bold** e [[Bem-vindo]] fim", "lazy bold e Bem-vindo fim"),
        ("- a\n\t- sub\nlazy **bold** e [[Bem-vindo]] fim", "lazy bold e Bem-vindo fim"),
        ("- [ ] a\n\t- [ ] sub\nNotas da reunião com **negrito** e [[Bem-vindo]] no meio.", "Notas da reunião com negrito e Bem-vindo no meio."),
        ("- a\n    - sub\nlazy **bold** e *it* fim", "lazy bold e it fim"),
        ("- item\nlazy one\nlazy **two** fim", "lazy two fim"),
        ("> - item\n> lazy **bold** fim", "lazy bold fim"),
        ("10. item\nlazy **bold** fim", "lazy bold fim"),
        ("- item\nreunião `código` e **negrito** fim", "reunião código e negrito fim"),
    ])
    func hidesTheMarksOfALazyLine(text: String, line: String) {
        #expect(visibleAway(text).components(separatedBy: "\n").last == line)
    }

    /// cmark-gfm counts where a code span or an HTML tag that breaks a line ends from the start of that line's text.
    @Test(arguments: [
        ("- a `code\nmore` end", "more end"),
        ("- b `code\n  more` end", "  more end"),
        ("- b ``code\n     more`` end", "     more end"),
        ("> c `code\n> more` end", "more end"),
        ("> [!note] T\n> c `code\n> more` end", "more end"),
        ("plain `code\nmore` end", "more end"),
        ("plain `co\nde\n   more` end", "   more end"),
    ])
    func hidesTheBackticksOfACodeSpanThatBreaksALine(text: String, line: String) {
        #expect(visibleAway(text).components(separatedBy: "\n").last == line)
    }

    /// cmark-gfm leaves a strikethrough's end on the line it starts on.
    @Test(arguments: [
        ("> q ~~zeta\nlazy xi~~ end", "q zeta\nlazy xi end"),
        ("- task ~~zeta\n  cont xi~~ end", "task zeta\n  cont xi end"),
        ("plain ~~sa\nsb~~ end", "plain sa\nsb end"),
        ("plain ~sa\nsb~ end", "plain sa\nsb end"),
    ])
    func hidesTheTildesOfAStrikethroughThatBreaksALine(text: String, lines: String) {
        #expect(visibleAway(text).hasSuffix(lines), "\(visibleAway(text).debugDescription)")
    }

    @Test(arguments: [
        ("> q ~~zeta\nlazy xi~~ end", "~~zeta\nlazy xi~~"),
        ("plain ~~sa\nsb~~ end", "~~sa\nsb~~"),
    ])
    func strikesThroughBothLines(text: String, struck: String) {
        let spans = SyntaxHighlighter.spans(in: text).filter { $0.role == .strikethrough }
        #expect(spans.map { (text as NSString).substring(with: $0.range) } == [struck])
    }

    @Test(arguments: [
        "- a <span\nclass=\"x\"> end",
        "- b <span\n  class=\"x\"> end",
        "> c <span\n> class=\"x\"> end",
        "plain <span\nclass=\"x\"> end",
        "- d <span\n class=\"x\"> end",
    ])
    func mapsAnHTMLTagThatBreaksALineOntoItsBrackets(text: String) throws {
        let note = ParsedNote(text)
        let html = try #require(Self.first(InlineHTML.self, in: note.document))
        let found = text[try #require(note.map.range(of: html))]
        #expect(found.hasPrefix("<span") && found.hasSuffix("class=\"x\">"), "\(found.debugDescription)")
    }

    private static func first<Node: Markup>(_ type: Node.Type, in markup: Markup) -> Node? {
        if let node = markup as? Node { return node }
        return markup.children.lazy.compactMap { first(type, in: $0) }.first
    }

    @Test(arguments: ["- item\n", "> q\n"])
    func findsAFormulaOnALazyLineButNotInItsCode(container: String) {
        let text = container + "lazy **b** e $x$ e `$a$` fim"
        let formulas = LivePreview.analyze(text).math.map { (text as NSString).substring(with: $0.range) }
        #expect(formulas == ["$x$"])
    }

    /// Every span cmark-gfm finds maps to text that starts and ends with its own marks.
    @Test func mapsEveryInlineSpanOntoItsMarks() throws {
        var texts = [
            "- a\n  cont **b** e *c*",
            "- a\n     deep **b** fim",
            "> - item\n> lazy **bold** fim",
            "- [ ] a\n\t- [ ] sub\nlazy **bold** e `code` fim",
            "texto\ncontinua **aqui** e ~~ali~~",
            ">   text\n>   more **b**",
            "- a\n\tcont **b**",
            "- a\n cont **b**",
            "-\tfoo\n\tbar **b**",
            "> > q\n> lazy **b**",
            "para\n    > text **b**",
            "1.  x\n  lazy **b**",
            "- **a\nlazy b** fim",
            "- > q\n\tlazy `c` fim",
            "- a `code\nmore` fim",
            "- b ``code\n  more`` fim",
            "> c `code\n> more` e `x` fim",
            "- a `code\n more` fim",
            "1.  x `c\n  more` fim",
            "> q ~~zeta\nlazy xi~~ fim",
            "- task ~~zeta\n  cont **xi**~~ fim",
        ]
        let files = FileManager.default.enumerator(at: sampleVault, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            if url.pathExtension == "md" { texts.append(try String(contentsOf: url, encoding: .utf8)) }
        }
        for text in texts {
            let note = ParsedNote(text)
            for (markup, marks) in Self.spans(in: note.document) {
                guard let range = note.map.range(of: markup) else { continue }
                let found = text[range]
                #expect(marks.contains { found.hasPrefix($0) && found.hasSuffix($0) }, "\(found.debugDescription) in \(text.prefix(60).debugDescription)")
            }
        }
    }

    /// Table cells are left out: cmark-gfm takes the `\` out of a `\|` before it reads the cell, so what follows in
    /// the cell is a column off.
    private static func spans(in markup: Markup) -> [(Markup, [String])] {
        if markup is Table { return [] }
        let own: [(Markup, [String])] = switch markup {
        case is Strong: [(markup, ["**", "__"])]
        case is Emphasis: [(markup, ["*", "_"])]
        case is Strikethrough: [(markup, ["~"])]
        case is InlineCode: [(markup, ["`"])]
        default: []
        }
        return own + markup.children.flatMap { spans(in: $0) }
    }
}
