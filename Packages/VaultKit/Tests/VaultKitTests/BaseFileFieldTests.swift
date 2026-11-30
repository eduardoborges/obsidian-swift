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

    /// A Markdown link whose folder moved still finds the file by its name, in `file.links` as in
    /// `file.hasLink()` and `file.backlinks`.
    @Test func resolvesMarkdownLinksAsTheIndexDoes() {
        let moved = SyntheticVault([
            "Projetos/Site.md": "Veja [Ana](Antigo/Ana.md), [Bia](../Pessoas/Bia.md) e [Cid](Cid%20X.md).",
            "Pessoas/Ana.md": "",
            "Pessoas/Bia.md": "",
            "Pessoas/Cid X.md": "",
        ])
        let site = "Projetos/Site.md"
        #expect(moved.evaluate("file.links.map(value.asFile())", at: site)
            == .list([.file("Pessoas/Ana.md"), .file("Pessoas/Bia.md"), .file("Pessoas/Cid X.md")]))
        #expect(moved.evaluate(#"file.links.contains(file("Pessoas/Ana.md"))"#, at: site) == .bool(true))
        #expect(moved.evaluate(#"file.hasLink(file("Pessoas/Ana.md"))"#, at: site) == .bool(true))
        #expect(moved.evaluate("file.backlinks", at: "Pessoas/Ana.md") == .list([.file(site)]))
    }

    @Test func readsTagsOutsideCode() {
        #expect(vault.evaluate("file.tags", at: "Notas/Roteiro.md") == .list([.string("#projeto"), .string("#no-texto")]))
        #expect(vault.evaluate(#"file.hasTag("no-bloco")"#, at: "Notas/Roteiro.md") == .bool(false))
    }

    @Test func listsTheFilesThatLinkHere() {
        func backlinks(of path: String) -> BaseValue { vault.evaluate("file.backlinks", at: path) }
        #expect(backlinks(of: "Notas/Roteiro.md") == .list([.file("Duna.md"), .file("Ideias.md")]))
        #expect(backlinks(of: "capa.png") == .list([.file("Notas/Roteiro.md")]))
        // A link to a heading in the same note doesn't make the note its own backlink.
        #expect(backlinks(of: "Projetos/Roteiro do app.md") == .list([.file("Notas/Roteiro.md")]))
        #expect(backlinks(of: "Codigo.md") == .list([]))
        #expect(vault.evaluate("file.backlinks.contains(this)", at: "Notas/Roteiro.md", this: "Duna.md") == .bool(true))
    }

    /// They're files, so file fields and methods work on them.
    @Test func readsTheBacklinkFilesFields() {
        let roteiro = "Notas/Roteiro.md"
        #expect(vault.evaluate("file.backlinks.map(value.name)", at: roteiro) == .list([.string("Duna.md"), .string("Ideias.md")]))
        #expect(vault.evaluate(#"file.backlinks.filter(value.hasLink("Notas/Roteiro")).length"#, at: roteiro) == .number(2))
        #expect(vault.evaluate(#"file.backlinks.filter(value.hasTag("projeto"))"#, at: "Duna.md") == .list([.file(roteiro)]))
    }

    /// Working out backlinks resolves every link in the vault. A formula's preview runs on a copy of the
    /// query at each keystroke, so the copy uses the map the table already built.
    @Test func sharesTheBacklinksWithACopyOfTheQuery() throws {
        let query = vault.query()
        let roteiro = try #require(query.recordsByPath["Notas/Roteiro.md"])
        #expect(RowEvaluation(query: query, record: roteiro).evaluate("file.backlinks.length") == .number(2))

        let copy = query.with(try BaseFile.parse("formulas:\n  n: file.backlinks.length\n"))
        #expect(copy.backlinkMap === query.backlinkMap)
        #expect(copy.preview("file.backlinks.length", key: "n", rows: ["Notas/Roteiro.md"]).values == [.number(2)])

        // A note read again with the same links keeps the map. One whose links changed gets a new one, and
        // the query it came from keeps the notes it had.
        let duna = try #require(query.recordsByPath["Duna.md"]).item
        copy.replace(BaseRecord(item: duna, text: "---\nnota: 5\n---\nSobre [[Notas/Roteiro|o roteiro]].", size: 0, created: nil, modified: nil))
        #expect(copy.backlinkMap === query.backlinkMap)
        copy.replace(BaseRecord(item: duna, text: "Sobre nada.", size: 0, created: nil, modified: nil))
        #expect(copy.backlinkMap !== query.backlinkMap)
        #expect(copy.backlinks(to: "Notas/Roteiro.md") == ["Ideias.md"])
        #expect(query.backlinks(to: "Notas/Roteiro.md") == ["Duna.md", "Ideias.md"])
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
