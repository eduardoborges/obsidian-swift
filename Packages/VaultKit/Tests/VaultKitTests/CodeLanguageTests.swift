import Foundation
import Testing
@testable import VaultKit

struct CodeLanguageTests {
    @Test func readsTheFirstWordOfTheInfoString() {
        #expect(CodeLanguage.highlightName(info: "Swift") == "swift")
        #expect(CodeLanguage.highlightName(info: "js title=\"x.js\"") == "js")
        #expect(CodeLanguage.highlightName(info: "shell") == "bash")
        #expect(CodeLanguage.highlightName(info: "dataviewjs") == "javascript")
    }

    @Test func leavesPlainTextUncolored() {
        #expect(CodeLanguage.highlightName(info: nil) == nil)
        #expect(CodeLanguage.highlightName(info: "") == nil)
        #expect(CodeLanguage.highlightName(info: "text") == nil)
    }

    private func code(_ text: String) -> String? {
        let nsText = text as NSString
        let block = LivePreview.analyze(text).blocks.first { if case .codeBlock = $0.kind { true } else { false } }
        return block?.fencedCode(in: nsText).map(nsText.substring(with:))
    }

    @Test func findsTheLinesBetweenTheFences() {
        #expect(code("```swift\nlet a = 1\nlet b = 2\n```\nafter") == "let a = 1\nlet b = 2\n")
        #expect(code("~~~\nopen\n") == "open\n")
        #expect(code("- ```js\n  x()\n  ```") == "  x()\n")
        #expect(code("```\n```") == nil)
        #expect(code("    indented") == nil)
        #expect(code("> ```\n> quoted\n> ```") == nil)
        // The editor draws these.
        #expect(code("```base\nviews: []\n```") == nil)
        #expect(code("```mermaid\ngraph TD\n```") == nil)
    }
}
