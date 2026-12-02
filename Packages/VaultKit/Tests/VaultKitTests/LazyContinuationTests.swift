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
