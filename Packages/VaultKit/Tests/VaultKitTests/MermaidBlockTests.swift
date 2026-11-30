import Foundation
import Testing
@testable import VaultKit

@Suite struct MermaidBlockTests {
    @Test func theEditorDrawsMermaidBlocks() {
        let text = "Intro\n```mermaid\ngraph TD\nA --> B\n```\nAfter"
        let blocks = LivePreview.analyze(text).renderedCodeBlocks
        #expect(blocks.map(\.language) == ["mermaid"])
        #expect(blocks.first?.code(in: text as NSString) == "graph TD\nA --> B\n")
    }

    /// A node with the `internal-link` class names its note the way a wikilink's text does.
    @Test func aNodeNamesItsNoteAsAWikilinkWould() {
        #expect(WikiLink(linkText: "Bem-vindo") == WikiLink(target: "Bem-vindo"))
        #expect(WikiLink(linkText: "Plan#Week 1") == WikiLink(target: "Plan", heading: "Week 1"))
        #expect(WikiLink(linkText: " Note | shown ") == WikiLink(target: "Note", alias: "shown"))
    }
}
