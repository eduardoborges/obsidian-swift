import Foundation
import Testing
@testable import VaultKit

@Suite struct BacklinksTests {
    let tree: [VaultItem]
    let resolver: LinkResolver
    let entries: [String: VaultIndex.Entry]

    init() async throws {
        tree = try VaultScanner.scan(sampleVault)
        resolver = LinkResolver(tree: tree)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)
        entries = await index.allEntries
    }

    func backlinks(_ path: String) throws -> Backlinks {
        Backlinks(to: try #require(tree.item(atPath: path)), in: entries, resolver: resolver)
    }

    @Test func groupsLinksBySourceNote() throws {
        let linked = try backlinks("Áreas/Saúde/Treino.md").linked
        #expect(linked.map(\.source.path) == ["Diário/2026-11-29.md", "Bem-vindo.md", "Projetos/Roteiro do app.md"])
        #expect(linked.map { $0.mentions.map(\.text) } == [
            ["[[Treino#Semana atual]]"],
            ["[[Saúde/Treino#Semana atual|treino da semana]]"],
            ["[[Treino]]"],
        ])
    }

    @Test func showsTheLineAroundALink() throws {
        let diary = try #require(try backlinks("Áreas/Saúde/Treino.md").linked.first)
        let mention = try #require(diary.mentions.first)
        #expect(mention.before == "Treino de pernas, ver ")
        #expect(mention.after == ".")
        #expect(mention.line == 7)

        let text = try #require(entries["Diário/2026-11-29.md"]).text
        #expect((text as NSString).substring(with: mention.range) == mention.text)
    }

    @Test func countsMarkdownLinksHeadingLinksAndProperties() throws {
        let linked = try backlinks("Projetos/Roteiro do app.md").linked
        #expect(linked.map(\.source.path) == ["Diário/2026-11-29.md", "Bem-vindo.md", "Projetos/Referências.md"])
        #expect(linked[1].mentions.map(\.text) == ["[[Roteiro do app]]", "[Projetos em markdown](Projetos/Roteiro%20do%20app.md)"])

        let references = linked[2].mentions
        #expect(references.map(\.text) == ["[[Roteiro do app]]", "[[Roteiro do app#Fase 2|roteiro]]"])
        #expect(references[0].before == "relacionado: \"")
        #expect(references[0].after == "\"")
        #expect(references[0].line == 3)
    }

    @Test func findsLinksThatShowOtherText() throws {
        let linked = try backlinks("Bem-vindo.md").linked
        #expect(linked.map(\.source.path) == ["Projetos/Roteiro do app.md"])
        #expect(linked[0].mentions.map(\.text) == ["[[Bem-vindo|Obsidian]]"])
    }

    @Test func findsEmbedsOfAttachments() throws {
        let linked = try backlinks("Anexos/grafico-cargas.png").linked
        #expect(linked.map(\.source.path) == ["Projetos/Referências.md", "Áreas/Saúde/Treino.md"])
        #expect(linked.map { $0.mentions.map(\.text) } == [["![Gráfico de cargas](Anexos/grafico-cargas.png)"], ["![[grafico-cargas.png]]"]])
    }

    @Test func listsNothingForANoteNobodyLinks() throws {
        #expect(try backlinks("Ideias soltas.md").linked.map(\.source.path) == ["Bem-vindo.md", "Leituras/Duna.md", "Projetos/Roteiro do app.md"])
        #expect(try backlinks("Rascunho vazio.md").linked.isEmpty)
    }

    @Test func linksToBlocksAndEmbeddedNotesCount() async throws {
        let vault = try copyOfSampleVault()
        let note = "# Outra\n\nVer [[Referências#^apoio]] e\n\n![[Referências]]\n\n```\n[[Referências]]\n```\n"
        try Data(note.utf8).write(to: vault.appending(path: "Outra.md"))
        let tree = try VaultScanner.scan(vault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)

        let file = try #require(tree.item(atPath: "Projetos/Referências.md"))
        let linked = await index.backlinks(to: file, resolver: LinkResolver(tree: tree)).linked
        #expect(linked.map(\.source.path) == ["Outra.md"])
        #expect(linked[0].mentions.map(\.text) == ["[[Referências#^apoio]]", "![[Referências]]"])
        #expect(linked[0].mentions.map(\.line) == [2, 4])
    }

    @Test func cutsALongLineAroundTheMention() {
        let words = String(repeating: "palavra ", count: 30)
        let text = words + "[[Treino]]" + " " + words
        let scan = NoteScan(text: text, propertyLinks: [])
        let mention = scan.mention(at: scan.links[0].range)
        #expect(mention.before.hasPrefix("…"))
        #expect(mention.before.count == 81)
        #expect(mention.after.hasSuffix("…"))
        #expect(mention.after.count == 81)
    }
}

@Suite struct OutgoingLinkTests {
    let tree: [VaultItem]
    let resolver: LinkResolver

    init() throws {
        tree = try VaultScanner.scan(sampleVault)
        resolver = LinkResolver(tree: tree)
    }

    func outgoing(_ path: String) throws -> [OutgoingLink] {
        let text = try NoteStore.load(sampleVault.appending(path: path)).text
        return OutgoingLink.links(in: text, at: path, resolver: resolver)
    }

    @Test func listsEachLinkedFileOnce() throws {
        let links = try outgoing("Bem-vindo.md")
        #expect(links.map(\.file?.path) == [
            "Projetos/Roteiro do app.md", "Diário/2026-11-29.md", "Áreas/Saúde/Treino.md", "Ideias soltas.md",
        ])
        #expect(links.map(\.mentions.count) == [2, 1, 1, 1])
        #expect(links.map(\.target) == ["Roteiro do app", "2026-11-29", "Saúde/Treino", "Ideias soltas"])
    }

    @Test func marksLinksThatMatchNoFile() throws {
        let links = try outgoing("Ideias soltas.md")
        #expect(links.count == 1)
        #expect(links[0].file == nil)
        #expect(links[0].target == "Nota que não existe")
        #expect(links[0].mentions[0].before == "- Ligar com ")
    }

    @Test func includesPropertiesAndEmbeds() throws {
        let links = try outgoing("Projetos/Referências.md")
        #expect(links.map(\.file?.path) == ["Projetos/Roteiro do app.md", "Leituras/Clean Code.md", "Anexos/grafico-cargas.png"])
        #expect(links[0].mentions.map(\.line) == [3, 7])
    }

    @Test func decodesAMarkdownPathThatMatchesNothing() {
        let links = OutgoingLink.links(in: "[x](Sem%20nota.md) e [[#Só aqui]]", at: "Nota.md", resolver: resolver)
        #expect(links.map(\.target) == ["Sem nota.md"])
        #expect(links[0].file == nil)
    }
}

