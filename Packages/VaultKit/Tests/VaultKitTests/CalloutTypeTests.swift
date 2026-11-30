import Foundation
import Testing
@testable import VaultKit

struct CalloutTypeTests {
    private func setting(_ type: String, at location: Int, in text: String) -> String? {
        let blocks = LivePreview.analyze(text).blocks
        guard let callout = CalloutType.callout(at: location, in: blocks, text: text as NSString),
              let edit = CalloutType.edit(setting: type, of: callout, in: text as NSString) else { return nil }
        return TextEdit.applying([edit], to: text)
    }

    @Test func keepsTheSignAndTheTitle() {
        #expect(setting("warning", at: 3, in: "> [!tip]- Cuidado\n> corpo\n") == "> [!warning]- Cuidado\n> corpo\n")
        #expect(setting("bug", at: 0, in: "> [!NOTE]+\n> x") == "> [!bug]+\n> x")
    }

    @Test func theCaretAnywhereInTheCalloutPicksIt() {
        #expect(setting("info", at: 20, in: "> [!tip] Título\n> corpo longo\n") == "> [!info] Título\n> corpo longo\n")
    }

    /// A callout's block includes its last line break, but the start of the next line is outside it. The end of a
    /// callout that ends the note is inside.
    @Test func theStartOfTheNextLineIsOutside() {
        #expect(setting("bug", at: 23, in: "> [!tip]- Title\n> Body\n\nAfter\n") == nil)
        let text = "> [!note] Nota\n> corpo\n# Seção\ntexto\n"
        #expect(setting("bug", at: (text as NSString).range(of: "# Seção").location, in: text) == nil)
        #expect(setting("bug", at: 22, in: "> [!note] Nota\n> corpo") == "> [!bug] Nota\n> corpo")
        #expect(setting("bug", at: 22, in: "> [!note] Nota\n> corpo\n") == "> [!bug] Nota\n> corpo\n")
    }

    @Test func picksTheInnermostCallout() {
        // The `>` line on its own ends the inner callout, or `> fim` would carry on its paragraph.
        let text = "> [!note] Fora\n> > [!todo]- Dentro\n> > item\n>\n> fim\n"
        let inner = (text as NSString).range(of: "item").location
        #expect(setting("success", at: inner, in: text) == "> [!note] Fora\n> > [!success]- Dentro\n> > item\n>\n> fim\n")
        let outer = (text as NSString).range(of: "fim").location
        #expect(setting("quote", at: outer, in: text) == "> [!quote] Fora\n> > [!todo]- Dentro\n> > item\n>\n> fim\n")
    }

    @Test func nothingChangesOutsideACalloutOrForTheSameType() {
        #expect(setting("tip", at: 2, in: "> citação\n") == nil)
        #expect(setting("tip", at: 2, in: "texto\n") == nil)
        #expect(setting("tip", at: 3, in: "> [!tip] Já é\n") == nil)
    }

    @Test func readingViewGoesByLine() throws {
        let text = "---\na: 1\n---\n> [!note] Um\n> > [!info]- Dois\n> > mais\n"
        let outer = try #require(CalloutType.edit(setting: "danger", ofCalloutOnLine: 3, in: text))
        #expect(TextEdit.applying([outer], to: text) == "---\na: 1\n---\n> [!danger] Um\n> > [!info]- Dois\n> > mais\n")
        let inner = try #require(CalloutType.edit(setting: "example", ofCalloutOnLine: 4, in: text))
        #expect(TextEdit.applying([inner], to: text) == "---\na: 1\n---\n> [!note] Um\n> > [!example]- Dois\n> > mais\n")
        #expect(CalloutType.edit(setting: "danger", ofCalloutOnLine: 5, in: text) == nil)
    }
}
