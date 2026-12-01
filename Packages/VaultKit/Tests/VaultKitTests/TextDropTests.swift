import Foundation
import Testing
@testable import VaultKit

@Suite struct TextDropTests {
    // MARK: What goes in

    @Test func plainTextGoesInAsItIs() {
        #expect(TextDrop.content(plainText: "uma frase", convertsHTML: true) == .text("uma frase"))
        #expect(TextDrop.content(plainText: "", convertsHTML: true) == nil)
        #expect(TextDrop.content(plainText: nil, convertsHTML: true) == nil)
    }

    @Test func markdownWinsOverHTMLAndText() {
        let content = TextDrop.content(plainText: "a\tb", markdown: "| a | b |", html: "<table><tr><td>a</td></tr></table>", convertsHTML: true)
        #expect(content == .markdown("| a | b |"))
    }

    @Test func htmlGoesInAsMarkdownWhileTheSettingIsOn() {
        let html = "<p>Leia <b>isto</b> e <a href=\"https://obsidian.md\">aquilo</a></p>"
        #expect(TextDrop.content(plainText: "Leia isto e aquilo", html: html, convertsHTML: true)
            == .markdown("Leia **isto** e [aquilo](https://obsidian.md)"))
        // With the setting off, the plain text goes in and the web address beside the HTML is ignored, as in Obsidian.
        #expect(TextDrop.content(plainText: "Leia isto e aquilo", html: html, url: "https://obsidian.md", convertsHTML: false)
            == .text("Leia isto e aquilo"))
        // HTML that turns into nothing leaves the plain text.
        #expect(TextDrop.content(plainText: "texto", html: "<p></p>", convertsHTML: true) == .text("texto"))
    }

    @Test func obsidiansOwnCopyGoesInAsItsPlainText() {
        let html = "<!-- obsidian --><p><strong>negrito</strong></p>"
        #expect(TextDrop.content(plainText: "**negrito**", markdown: "**negrito**", html: html, convertsHTML: true) == .text("**negrito**"))
    }

    @Test func aWebAddressGoesInAsALinkWithItsText() {
        #expect(TextDrop.content(plainText: "Obsidian", url: "https://obsidian.md/", convertsHTML: true)
            == .markdown("[Obsidian](https://obsidian.md/)"))
        // A link to a picture is an embed.
        #expect(TextDrop.content(plainText: "Gráfico", url: "https://example.com/a/grafico.PNG", convertsHTML: true)
            == .markdown("![Gráfico](https://example.com/a/grafico.PNG)"))
        // Obsidian counts the query as part of the extension, so this isn't a picture.
        #expect(TextDrop.content(plainText: "Gráfico", url: "https://example.com/grafico.png?w=2", convertsHTML: true)
            == .markdown("[Gráfico](https://example.com/grafico.png?w=2)"))
        // With no text, the address alone.
        #expect(TextDrop.content(plainText: nil, url: "https://obsidian.md/", convertsHTML: true) == .markdown("https://obsidian.md/"))
    }

    @Test func aWebAddressWhoseTextIsTheAddressGoesInAsText() {
        #expect(TextDrop.content(plainText: "HTTPS://Obsidian.md/", url: "https://obsidian.md/", convertsHTML: true)
            == .text("HTTPS://Obsidian.md/"))
        #expect(TextDrop.content(plainText: "https://pt.wikipedia.org/wiki/Café", url: "https://pt.wikipedia.org/wiki/Caf%C3%A9", convertsHTML: true)
            == .text("https://pt.wikipedia.org/wiki/Café"))
    }

    @Test func shiftDropsThePlainText() {
        #expect(TextDrop.content(plainText: "Obsidian", markdown: "**Obsidian**", url: "https://obsidian.md/", convertsHTML: true, asPlainText: true)
            == .text("Obsidian"))
    }

    // MARK: Where it goes

    @Test func copiesTextToTheDropPoint() throws {
        let edit = try #require(TextDrop.edit(inserting: "novo ", at: 6, in: "Antes depois"))
        #expect(apply(edit, to: "Antes depois") == "Antes novo depois")
        #expect(edit.dropped == NSRange(location: 6, length: 5))
    }

    @Test func movesTextForwardAndBack() throws {
        let text = "um dois três quatro"
        // "dois " to before "quatro".
        let forward = try #require(TextDrop.edit(inserting: "dois ", at: 13, moving: [NSRange(location: 3, length: 5)], in: text as NSString))
        #expect(apply(forward, to: text) == "um três dois quatro")
        #expect(((apply(forward, to: text) as NSString).substring(with: forward.dropped)) == "dois ")

        // "quatro" to the start.
        let back = try #require(TextDrop.edit(inserting: "quatro", at: 0, moving: [NSRange(location: 13, length: 6)], in: text as NSString))
        #expect(apply(back, to: text) == "quatroum dois três ")
        #expect(back.dropped == NSRange(location: 0, length: 6))
    }

    @Test func movesEveryRangeOfAMultipleSelection() throws {
        let text = "a1 b2 c3 d4"
        let edit = try #require(TextDrop.edit(inserting: "a1c3", at: 11, moving: [NSRange(location: 6, length: 2), NSRange(location: 0, length: 2)], in: text as NSString))
        #expect(apply(edit, to: text) == " b2  d4a1c3")
        #expect(((apply(edit, to: text) as NSString).substring(with: edit.dropped)) == "a1c3")
    }

    @Test func aMoveOntoItselfChangesNothing() {
        let moved = [NSRange(location: 3, length: 5)]
        for location in [3, 5, 8] {
            #expect(TextDrop.edit(inserting: "dois ", at: location, moving: moved, in: "um dois três") == nil)
        }
        #expect(TextDrop.edit(inserting: "", at: 0, in: "texto") == nil)
    }

    @Test func textDroppedUnderATableGoesOnALineOfItsOwn() throws {
        let text = "| a | b |\n| - | - |\n| 1 | 2 |\n\nDepois\n" as NSString
        let tables = LivePreview.analyze(text as String).renderedTables
        let blank = NSMaxRange(try #require(tables.first).range)
        let edit = try #require(TextDrop.edit(inserting: "solto", at: blank, in: text, tables: tables))
        let result = apply(edit, to: text as String)
        #expect(result == "| a | b |\n| - | - |\n| 1 | 2 |\n\nsolto\n\nDepois\n")
        #expect((result as NSString).substring(with: edit.dropped) == "solto")
    }

    private func apply(_ edit: TextDrop.Edit, to text: String) -> String {
        let result = NSMutableString(string: text)
        for change in edit.edits.reversed() {
            result.replaceCharacters(in: change.range, with: change.replacement)
        }
        return result as String
    }
}
