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
        #expect(linked.map(\.source.path) == ["Diário/2026-11-29.md", "Bem-vindo.md", "Projetos/Mapa do app.canvas", "Projetos/Roteiro do app.md"])
        #expect(linked.map { $0.mentions.map(\.text) } == [
            ["[[Treino#Semana atual]]"],
            ["[[Saúde/Treino#Semana atual|treino da semana]]"],
            // A file card, which has no line to show.
            [],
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
        #expect(linked.map(\.source.path) == [
            "Diário/2026-11-29.md", "Bem-vindo.md", "Projetos/Mapa do app.canvas", "Projetos/Painel de anexos.canvas",
            "Projetos/Referências.md",
        ])
        #expect(linked[1].mentions.map(\.text) == ["[[Roteiro do app]]", "[Projetos em markdown](Projetos/Roteiro%20do%20app.md)"])

        let references = linked[4].mentions
        #expect(references.map(\.text) == ["[[Roteiro do app]]", "[[Roteiro do app#Fase 2|roteiro]]"])
        #expect(references[0].before == "relacionado: \"")
        #expect(references[0].after == "\"")
        #expect(references[0].line == 3)
    }

    @Test func findsLinksThatShowOtherText() throws {
        let linked = try backlinks("Bem-vindo.md").linked
        #expect(linked.map(\.source.path) == ["Projetos/Mapa do app.canvas", "Projetos/Painel de anexos.canvas", "Projetos/Roteiro do app.md"])
        #expect(linked.map { $0.mentions.map(\.text) } == [["[[Bem-vindo|Obsidian]]"], ["[[Bem-vindo]]"], ["[[Bem-vindo|Obsidian]]"]])
    }

    @Test func findsEmbedsOfAttachments() throws {
        let linked = try backlinks("Anexos/grafico-cargas.png").linked
        #expect(linked.map(\.source.path) == ["Projetos/Mapa do app.canvas", "Projetos/Referências.md", "Áreas/Saúde/Treino.md"])
        #expect(linked.map { $0.mentions.map(\.text) } == [[], ["![Gráfico de cargas](Anexos/grafico-cargas.png)"], ["![[grafico-cargas.png]]"]])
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
        // The canvases show the note in file cards.
        #expect(linked.map(\.source.path) == ["Projetos/Mapa do app.canvas", "Outra.md", "Projetos/Painel de anexos.canvas"])
        #expect(linked[1].mentions.map(\.text) == ["[[Referências#^apoio]]", "![[Referências]]"])
        #expect(linked[1].mentions.map(\.line) == [2, 4])
    }

    @Test func findsTheNameWrittenAsPlainText() throws {
        let unlinked = try backlinks("Áreas/Saúde/Treino.md").unlinked
        #expect(unlinked.map(\.source.path) == ["Diário/2026-11-29.md"])
        let mention = try #require(unlinked.first?.mentions.first)
        #expect(mention.text == "Treino")
        #expect(mention.before == "")
        #expect(mention.after == " de pernas, ver [[Treino#Semana atual]].")
        #expect(mention.line == 7)
    }

    @Test func skipsTheNameInsideALink() throws {
        // "Clean Code" is the label of a Markdown link in Referências, and "treino" the alias of a wikilink in Bem-vindo.
        #expect(try backlinks("Leituras/Clean Code.md").unlinked.isEmpty)
        #expect(try backlinks("Áreas/Saúde/Treino.md").unlinked.allSatisfy { $0.source.path != "Bem-vindo.md" })
    }

    @Test func matchesAliasesAndWholeWordsInAnyCase() async throws {
        let vault = try copyOfSampleVault()
        let note = """
        ---
        resumo: Treino
        ---
        Fui à ACADEMIA, depois treino.
        Treinos não contam, nem #treino, `Treino` ou [Treino](https://exemplo.com).

        ```
        Treino
        ```
        <div>Treino</div>
        """
        try Data(note.utf8).write(to: vault.appending(path: "Outra.md"))
        let tree = try VaultScanner.scan(vault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)

        let treino = try #require(tree.item(atPath: "Áreas/Saúde/Treino.md"))
        let unlinked = await index.backlinks(to: treino, resolver: LinkResolver(tree: tree)).unlinked
        let outra = try #require(unlinked.first { $0.source.path == "Outra.md" })
        #expect(outra.mentions.map(\.text) == ["ACADEMIA", "treino"])
        #expect(outra.mentions.map(\.line) == [3, 3])
        #expect(outra.mentions[1].before == "Fui à ACADEMIA, depois ")
    }

    @Test func skipsTheNameInsideABareWebAddress() {
        let scan = NoteScan(text: "Ver https://exemplo.com/treino e exemplo.com/treino, depois treino.", propertyLinks: [])
        #expect(scan.plainMentions(of: ["Treino"]).map(\.before) == ["Ver https://exemplo.com/treino e exemplo.com/", "Ver https://exemplo.com/treino e exemplo.com/treino, depois "])
    }

    @Test func skipsTheTypeOfACallout() {
        let text = "> [!info] Lembrete\n> corpo\n\n> > [!todo-list]+ Info e list\n\n- > [!INFO]\n"
        let scan = NoteScan(text: text, propertyLinks: [])
        #expect(scan.plainMentions(of: ["Info"]).map(\.before) == ["> > [!todo-list]+ "])
        #expect(scan.plainMentions(of: ["List"]).map(\.before) == ["> > [!todo-list]+ Info e "])
    }

    @Test func skipsANameThatOnlyBeginsLongerWords() {
        let scan = NoteScan(text: "Ver [[Nota 10]], Nota 12 e Nota 1x.\n", propertyLinks: [])
        #expect(scan.plainMentions(of: ["Nota 1"]).isEmpty)
        #expect(!NoteScan.mayHoldWholeWord("nota 1", in: scan.foldedText))
    }

    @Test func letsThroughEveryNoteThatMightHoldTheName() {
        #expect(NoteScan.mayHoldWholeWord("nota 1", in: "ver nota 10 e (nota 1)."))
        #expect(NoteScan.mayHoldWholeWord("nota 1", in: "nota 1"))
        #expect(NoteScan.mayHoldWholeWord("treino", in: "ótreino"))
        #expect(NoteScan.mayHoldWholeWord("🏋️ treino", in: "x🏋️ treinoy") == false)
        #expect(NoteScan.mayHoldWholeWord("#treino", in: "a#treino"))
        #expect(!NoteScan.mayHoldWholeWord("treino", in: "treinos e _treino"))
        #expect(!NoteScan.mayHoldWholeWord("", in: "treino"))
    }

    @Test func skipsABlockID() {
        let scan = NoteScan(text: "Treino de hoje ^treino\n", propertyLinks: [])
        #expect(scan.plainMentions(of: ["Treino"]).map(\.range.location) == [0])
    }

    @Test func skipsAReferenceDefinitionButNotAFootnote() {
        let text = "Ver [ref-treino]\n\n[ref-treino]: Treino.md\n[^1]: Treino de pernas\n"
        let scan = NoteScan(text: text, propertyLinks: [])
        #expect(scan.plainMentions(of: ["Treino"]).map(\.line) == [3])
    }

    @Test func handlesEmojiNamesAndDecomposedText() {
        let scan = NoteScan(text: "Ver 📸 Evidencias e x📸 Evidencias. Sau\u{301}de ou Saúdes", propertyLinks: [])
        #expect(scan.plainMentions(of: ["📸 Evidencias"]).map(\.before) == ["Ver ", "Ver 📸 Evidencias e x"])
        #expect(scan.plainMentions(of: ["Saúde"]).map(\.text) == ["Sau\u{301}de"])
    }

    // MARK: Canvases

    @Test func aLinkInACanvasTextCardShowsItsLineInTheCard() throws {
        let canvas = try #require(try backlinks("Bem-vindo.md").linked.first)
        let mention = try #require(canvas.mentions.first)
        #expect(mention.card == "c3d2e4f5a6b7c8d9")
        #expect(mention.line == 2)
        #expect(mention.before == "Um cliente **nativo** para ")
        #expect(mention.after == ".")
        #expect(mention.range == NSRange(location: 44, length: 22))
    }

    @Test func fileCardsAndGroupBackgroundsListTheCanvasWithoutALine() throws {
        for path in ["Anexos/paisagem.png", "Anexos/icone.png", "Leituras.base", "Anexos/exame.pdf"] {
            let canvas = try backlinks(path).linked.first { $0.source.path == "Projetos/Painel de anexos.canvas" }
            #expect(canvas?.mentions == [], "\(path)")
        }
    }

    @Test func countsWhatObsidianCountsInACanvas() async throws {
        let vault = try copyOfSampleVault()
        let canvas = """
            {"nodes": [
                {"id": "a", "type": "text", "x": 0, "y": 0, "width": 200, "height": 100,
                 "text": "---\\nrelacionado: \\"[[Ideias soltas]]\\"\\n---\\nVer ![[Ideias soltas]] e `[[Ideias soltas]]`, Ideias soltas."},
                {"id": "c", "type": "text", "text": "[[Ideias soltas]]", "x": 300, "y": 200, "width": 200, "height": 100},
                {"id": "b", "type": "text", "text": "[[Ideias soltas]]", "x": 0, "y": 200, "width": 200, "height": 100},
                {"id": "f", "type": "file", "file": "Rascunho vazio.md", "x": 0, "y": 400, "width": 200, "height": 100},
                {"id": "u", "type": "link", "url": "Leituras/Duna.md", "x": 300, "y": 400, "width": 200, "height": 100}
            ]}
            """
        try Data(canvas.utf8).write(to: vault.appending(path: "Projetos/Quadro.canvas"))
        let tree = try VaultScanner.scan(vault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)
        let resolver = LinkResolver(tree: tree)
        func backlinks(_ path: String) async throws -> Backlinks {
            await index.backlinks(to: try #require(tree.item(atPath: path)), resolver: resolver)
        }

        let ideas = try await backlinks("Ideias soltas.md")
        let quadro = try #require(ideas.linked.first { $0.source.path == "Projetos/Quadro.canvas" })
        // The embed counts, but not the property or the code, and the cards go top to bottom, then left to right.
        #expect(quadro.mentions.map(\.text) == ["![[Ideias soltas]]", "[[Ideias soltas]]", "[[Ideias soltas]]"])
        #expect(quadro.mentions.map(\.card) == ["a", "b", "c"])
        #expect(Set(quadro.mentions).count == 3)
        // Obsidian looks for unlinked mentions in notes only.
        #expect(ideas.unlinked.allSatisfy { $0.source.kind == .note })

        #expect(try await backlinks("Rascunho vazio.md").linked.map(\.source.path) == ["Projetos/Quadro.canvas"])
        // A link card's address is a web page, even when it reads like a path.
        #expect(try await backlinks("Leituras/Duna.md").linked.allSatisfy { $0.source.path != "Projetos/Quadro.canvas" })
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

@Suite struct LinkingMentionTests {
    let tree: [VaultItem]
    let resolver: LinkResolver
    let treino: VaultItem

    init() throws {
        tree = try VaultScanner.scan(sampleVault)
        resolver = LinkResolver(tree: tree)
        treino = try #require(tree.item(atPath: "Áreas/Saúde/Treino.md"))
    }

    func mention(of names: [String], in text: String) throws -> Mention {
        try #require(NoteScan(text: text, propertyLinks: []).plainMentions(of: names).first)
    }

    @Test func turnsAMentionIntoALink() async throws {
        let index = VaultIndex()
        await index.update(files: tree.allFiles)
        let backlinks = await index.backlinks(to: treino, resolver: resolver)
        let mention = try #require(backlinks.unlinked.first?.mentions.first)
        let text = try NoteStore.load(sampleVault.appending(path: "Diário/2026-11-29.md")).text

        let linked = try mention.linking(to: treino, in: text, resolver: resolver)
        #expect(linked == text.replacingOccurrences(of: "Treino de pernas", with: "[[Treino]] de pernas"))
    }

    @Test func aSavedLinkMovesTheMentionToLinked() async throws {
        let vault = try copyOfSampleVault()
        let tree = try VaultScanner.scan(vault)
        let resolver = LinkResolver(tree: tree)
        let treino = try #require(tree.item(atPath: "Áreas/Saúde/Treino.md"))
        let index = VaultIndex()
        await index.update(files: tree.allFiles)

        let before = await index.backlinks(to: treino, resolver: resolver)
        let group = try #require(before.unlinked.first)
        let snapshot = try NoteStore.load(group.source.url)
        let text = try group.mentions[0].linking(to: treino, in: snapshot.text, resolver: resolver)
        _ = try NoteStore.save(text, to: group.source.url, replacing: snapshot)

        #expect(await index.update(files: tree.allFiles) == [group.source.path])
        let after = await index.backlinks(to: treino, resolver: resolver)
        #expect(after.unlinked.isEmpty)
        let linked = try #require(after.linked.first { $0.source.path == group.source.path })
        #expect(linked.mentions.map(\.text) == ["[[Treino]]", "[[Treino#Semana atual]]"])
    }

    @Test func keepsTheTextAsWrittenWhenItDiffers() throws {
        let text = "Hoje tem treino, e a ACADEMIA abre cedo."
        let lowercase = try mention(of: ["Treino"], in: text)
        #expect(try lowercase.linking(to: treino, in: text, resolver: resolver) == "Hoje tem [[Treino|treino]], e a ACADEMIA abre cedo.")
        let alias = try mention(of: ["Academia"], in: text)
        #expect(try alias.linking(to: treino, in: text, resolver: resolver) == "Hoje tem treino, e a [[Treino|ACADEMIA]] abre cedo.")
    }

    @Test func escapesThePipeInATable() throws {
        let text = "| Dia | Foco |\n| --- | --- |\n| Seg | treino |\n"
        let mention = try mention(of: ["Treino"], in: text)
        #expect(try mention.linking(to: treino, in: text, resolver: resolver) == "| Dia | Foco |\n| --- | --- |\n| Seg | [[Treino\\|treino]] |\n")
    }

    @Test func refusesWhenTheTextChanged() throws {
        let mention = try mention(of: ["Treino"], in: "Treino hoje")
        #expect(throws: LinkingError.textChanged) { try mention.linking(to: treino, in: "Mais um treino hoje", resolver: resolver) }
        #expect(throws: LinkingError.textChanged) { try mention.linking(to: treino, in: "Tre", resolver: resolver) }
    }

    @Test func refusesAMentionFromAListFoundBeforeAnotherBecameALink() throws {
        let text = "Hoje treino e treino amanhã.\n"
        let mentions = NoteScan(text: text, propertyLinks: []).plainMentions(of: ["Treino"])
        let linked = try mentions[0].linking(to: treino, in: text, resolver: resolver)
        #expect(linked == "Hoje [[Treino|treino]] e treino amanhã.\n")

        // The second mention's old range now holds the alias just written.
        #expect(throws: LinkingError.textChanged) { try mentions[1].linking(to: treino, in: linked, resolver: resolver) }
        #expect(throws: LinkingError.textChanged) { try mentions[0].linking(to: treino, in: linked, resolver: resolver) }
    }

    @Test func refusesAMentionRightAfterAnExclamationMark() throws {
        let text = "Bora!Treino hoje"
        let mention = try mention(of: ["Treino"], in: text)
        #expect(throws: LinkingError.wouldEmbed) { try mention.linking(to: treino, in: text, resolver: resolver) }
    }

    @Test func refusesANameALinkCantHold() throws {
        let note = VaultItem(url: URL(filePath: "/vault/C# & F#.md"), path: "C# & F#.md", kind: .note, children: nil)
        let text = "Prefiro C# & F# a Java."
        let mention = try mention(of: ["C# & F#"], in: text)
        #expect(throws: LinkingError.unlinkableName) { try mention.linking(to: note, in: text, resolver: resolver) }
    }

    @Test func writesThePathWhenAnotherNoteHasTheSameName() throws {
        let vault = try copyOfSampleVault()
        try FileManager.default.createDirectory(at: vault.appending(path: "Arquivo"), withIntermediateDirectories: true)
        try Data("# Treino antigo".utf8).write(to: vault.appending(path: "Arquivo/Treino.md"))
        let tree = try VaultScanner.scan(vault)
        let resolver = LinkResolver(tree: tree)
        let treino = try #require(tree.item(atPath: "Áreas/Saúde/Treino.md"))

        #expect(resolver.resolve(WikiLink(target: "Treino"))?.path == "Arquivo/Treino.md")
        let text = "Treino de hoje"
        let linked = try mention(of: ["Treino"], in: text).linking(to: treino, in: text, resolver: resolver)
        #expect(linked == "[[Áreas/Saúde/Treino|Treino]] de hoje")
        guard case .wikiLink(let link)? = InlineScanner.matches(in: linked).first?.kind else {
            Issue.record("No link in \(linked)")
            return
        }
        #expect(resolver.resolve(link)?.path == treino.path)

        for file in tree.allFiles {
            #expect(resolver.resolve(WikiLink(target: resolver.linkTarget(for: file)))?.path == file.path)
        }
    }
}
