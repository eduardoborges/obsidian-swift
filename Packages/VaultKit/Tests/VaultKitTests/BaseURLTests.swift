import Foundation
import Testing
@testable import VaultKit

/// URLs, `image()` and `icon()`.
@Suite struct BaseURLTests {
    let vault = SyntheticVault([
        "Projeto.md": """
            ---
            site: https://obsidian.md/help
            nota: "Nota: veja https://obsidian.md"
            capa: "![[capa.png]]"
            capa-link: "[[capa.png]]"
            ---
            """,
        "Anexos/capa.png": nil,
    ])

    func evaluate(_ source: String) -> BaseValue {
        vault.evaluate(source, at: "Projeto.md")
    }

    @Test func readsAPropertyThatHoldsAWebAddressAsAURL() {
        #expect(evaluate("site") == .url("https://obsidian.md/help"))
        #expect(evaluate("nota") == .string("Nota: veja https://obsidian.md"))
        #expect(evaluate("site.isType('url')") == .bool(true))
    }

    /// URLs take every text method, as Obsidian's help says, and compare by their address.
    @Test func treatsAURLAsTextInFormulas() {
        #expect(evaluate("site.contains('obsidian')") == .bool(true))
        #expect(evaluate("site.replace('https://', '')") == .string("obsidian.md/help"))
        #expect(evaluate("site.length") == .number(24))
        #expect(evaluate("site.split('/')[2]") == .string("obsidian.md"))
        #expect(evaluate("'Site: ' + site") == .string("Site: https://obsidian.md/help"))
        #expect(evaluate("site == 'https://obsidian.md/help'") == .bool(true))
        #expect(evaluate("site == link('https://obsidian.md/help', 'Ajuda')") == .bool(true))
        #expect(evaluate("site > 'a'") == .bool(true))
        guard case .error = evaluate("site.asFile()") else { Issue.record("a URL has no link methods"); return }
    }

    @Test func editsAndWritesAURLAsItsAddress() {
        let site = BaseValue.url("https://obsidian.md/help")
        #expect(site.editingText == "https://obsidian.md/help")
        #expect(site.survivesEditing(forKey: "site"))
        #expect(PropertyType.inferred(forKey: "site", from: [site]) == .text)
        let text = "---\nsite: https://obsidian.md/help\n---\n"
        #expect(PropertyWriter.setting("site", to: site, in: text) == text)
    }

    @Test func makesURLsWithLink() {
        #expect(evaluate("link('https://obsidian.md', 'Obsidian')") == .url("https://obsidian.md", display: .text("Obsidian")))
        #expect(evaluate("link(site)") == .url("https://obsidian.md/help"))
        #expect(evaluate("link(site, 'Ajuda')") == .url("https://obsidian.md/help", display: .text("Ajuda")))
        #expect(evaluate("file(link('https://obsidian.md'))") == .null)
    }

    @Test func makesImagesFromPathsFilesLinksAndURLs() {
        #expect(evaluate("image('Anexos/capa.png')") == .image("Anexos/capa.png"))
        #expect(evaluate("image(file('Anexos/capa.png'))") == .image("Anexos/capa.png"))
        #expect(evaluate("image(capa)") == .image("Anexos/capa.png"))
        // `capa-link` reads as `capa - link`, so a key with a dash needs brackets.
        #expect(evaluate("image(capa-link)") == .null)
        #expect(evaluate("image(note['capa-link'])") == .image("Anexos/capa.png"))
        #expect(evaluate("image('https://obsidian.md/logo.svg')") == .image("https://obsidian.md/logo.svg"))
        #expect(evaluate("image(site)") == .image("https://obsidian.md/help"))
        #expect(evaluate("image(missing)") == .null)
    }

    @Test func makesIcons() {
        #expect(evaluate("icon('arrow-right')") == .icon("arrow-right"))
        #expect(evaluate("icon('arrow-right').isType('icon')") == .bool(true))
        let link = evaluate("link('Nova nota', icon('plus'))")
        #expect(link == .link(BaseLink(target: "Nova nota", display: .icon("plus"))))
        guard case .link(let value) = link else { return }
        #expect(value.label == "Nova nota")
        #expect(value.wikiText == "[[Nova nota]]")
    }
}
