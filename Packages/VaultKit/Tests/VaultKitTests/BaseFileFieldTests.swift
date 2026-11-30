import Foundation
import Testing
@testable import VaultKit

/// `file.links`, `file.embeds`, `file.tags`, `file.backlinks` and `file.hasLink()`, which read a note the way
/// the vault index does: links and tags inside code don't count.
@Suite struct BaseFileFieldTests {
    static let roteiro = """
        ---
        tags: [projeto]
        relacionado: "[[Ideias#Lista]]"
        ---
        Veja [[Duna]], [o roteiro](Projetos/Roteiro%20do%20app.md#Fase%201) e [o site](https://example.com).

        ![[capa.png]]
        ![foto](Anexos/foto.png)

        `[[Codigo]]` e #no-texto

        ```
        [[Bloco]] #no-bloco
        ```
        """

    let vault = SyntheticVault([
        "Notas/Roteiro.md": roteiro,
        "Duna.md": "Sobre [[Notas/Roteiro|o roteiro]].",
        "Ideias.md": "![[Roteiro]]",
        "Projetos/Roteiro do app.md": "Volta para [[#Fase 1]].",
        "Codigo.md": "",
        "Bloco.md": "",
        "capa.png": nil,
        "Anexos/foto.png": nil,
    ])

    func links(_ field: String, of path: String) -> [String] {
        guard case .list(let items) = vault.evaluate("file." + field, at: path) else { return [] }
        return items.map { if case .link(let link) = $0 { link.wikiText } else { "not a link: \($0)" } }
    }

    @Test func listsLinksInTheTextAndPropertiesButNotEmbedsOrCode() {
        #expect(links("links", of: "Notas/Roteiro.md") == ["[[Duna]]", "[[Projetos/Roteiro do app.md#Fase 1]]", "[[Ideias#Lista]]"])
    }

    @Test func listsEmbeds() {
        #expect(links("embeds", of: "Notas/Roteiro.md") == ["[[capa.png]]", "[[Anexos/foto.png]]"])
        #expect(links("embeds", of: "Duna.md").isEmpty)
    }

    /// The links resolve from the note that holds them, whichever row reads them.
    @Test func resolvesAFilesLinksFromThatFile() {
        let fromAnotherRow = vault.evaluate(#"file("Notas/Roteiro.md").links.map(value.asFile())"#, at: "Duna.md")
        #expect(fromAnotherRow == .list([.file("Duna.md"), .file("Projetos/Roteiro do app.md"), .file("Ideias.md")]))
        #expect(vault.evaluate(#"file.links.contains(file("Ideias.md"))"#, at: "Notas/Roteiro.md") == .bool(true))
    }

    @Test func readsTagsOutsideCode() {
        #expect(vault.evaluate("file.tags", at: "Notas/Roteiro.md") == .list([.string("#projeto"), .string("#no-texto")]))
        #expect(vault.evaluate(#"file.hasTag("no-bloco")"#, at: "Notas/Roteiro.md") == .bool(false))
    }

    @Test func listsTheFilesThatLinkHere() {
        #expect(links("backlinks", of: "Notas/Roteiro.md") == ["[[Duna]]", "[[Ideias]]"])
        #expect(links("backlinks", of: "capa.png") == ["[[Notas/Roteiro]]"])
        // A link to a heading in the same note doesn't make the note its own backlink.
        #expect(links("backlinks", of: "Projetos/Roteiro do app.md") == ["[[Notas/Roteiro]]"])
        #expect(links("backlinks", of: "Codigo.md").isEmpty)
        #expect(vault.evaluate("file.backlinks.contains(this)", at: "Notas/Roteiro.md", this: "Duna.md") == .bool(true))
    }

    @Test func findsLinksAndEmbedsWithHasLink() {
        let roteiro = "Notas/Roteiro.md"
        #expect(vault.evaluate(#"file.hasLink("Duna")"#, at: roteiro) == .bool(true))
        #expect(vault.evaluate(#"file.hasLink(file("Projetos/Roteiro do app.md"))"#, at: roteiro) == .bool(true))
        #expect(vault.evaluate(#"file.hasLink(link("foto.png"))"#, at: roteiro) == .bool(true))
        #expect(vault.evaluate(#"file.hasLink("Ideias.md")"#, at: roteiro) == .bool(true))
        #expect(vault.evaluate(#"file.hasLink("Codigo")"#, at: roteiro) == .bool(false))
        #expect(vault.evaluate(#"file.hasLink("Bloco")"#, at: roteiro) == .bool(false))
        #expect(vault.evaluate("file.hasLink(this)", at: "Ideias.md", this: roteiro) == .bool(true))
        #expect(vault.evaluate("file.hasLink(this.file)", at: "Duna.md", this: roteiro) == .bool(true))
        #expect(vault.evaluate(#"link("Duna").linksTo(file(this.file.path))"#, at: "Ideias.md", this: roteiro) == .bool(true))
    }
}
