import Foundation
import Testing
@testable import VaultKit

/// A vault in a temporary folder, written from a list of files, for tests that move files around.
struct TemporaryVault {
    let root: URL

    init(_ files: [String: String]) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    func tree() throws -> [VaultItem] {
        try VaultScanner.scan(root)
    }

    func item(_ path: String) throws -> VaultItem {
        try #require(try tree().item(atPath: path))
    }

    func text(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    func write(_ text: String, to path: String) throws {
        try Data(text.utf8).write(to: root.appending(path: path))
    }

    /// Renames the item at `path` on disk and returns the rewriter for that move.
    func rename(_ path: String, to name: String, settings: AppSettings = AppSettings()) throws -> LinkRewriter {
        let before = try tree()
        let destination = try FileOperations.rename(try item(path), to: name, inVault: root)
        return LinkRewriter(move: FileMove(source: path, destination: destination), before: LinkResolver(tree: before), after: LinkResolver(tree: try tree()), settings: settings)
    }

    /// Moves the item at `path` into `folder` on disk and returns the rewriter for that move.
    func move(_ path: String, toFolder folder: String, settings: AppSettings = AppSettings()) throws -> LinkRewriter {
        let before = try tree()
        let destination = try FileOperations.move(try item(path), toFolder: folder, inVault: root)
        return LinkRewriter(move: FileMove(source: path, destination: destination), before: LinkResolver(tree: before), after: LinkResolver(tree: try tree()), settings: settings)
    }

    /// Moves the items at `paths` into `folder` on disk, as a drag of several rows does, and returns one rewriter
    /// for all the moves.
    func move(_ paths: [String], toFolder folder: String) throws -> LinkRewriter {
        let before = try tree()
        let moves = try paths.map { path in
            FileMove(source: path, destination: try FileOperations.move(try item(path), toFolder: folder, inVault: root))
        }
        return LinkRewriter(moves: moves, before: LinkResolver(tree: before), after: LinkResolver(tree: try tree()))
    }
}

extension LinkRewriter {
    /// The paths each link in `text` reaches, in order: from `notePath` before the move, and from where the note
    /// is after it in `rewritten`, mapped back through the move. Links that reached nothing before are left out,
    /// and so are the links a move can't break, which can reach another file afterwards and keep their text.
    /// Equal lists mean every link the move could break still reaches the file it did.
    func reachedPaths(_ text: String, rewritten: String, notePath: String) -> (before: [String], after: [String]) {
        func links(_ text: String) -> [(link: IndexedLink, isMarkdown: Bool)] {
            var scan = BodyScan(note: ParsedNote(text))
            scan.run()
            return scan.links.map { ($0.link, $0.link.source == .markdownLink) }
                + scan.frontmatterLinks.map { (IndexedLink(source: .wikiLink, target: $0.link.target), false) }
        }
        let newNotePath = movedPath(notePath) ?? notePath
        var reachedBefore: [String] = []
        var reachedAfter: [String] = []
        for (old, new) in zip(links(text), links(rewritten)) {
            guard let file = before.resolve(old.link, from: notePath) else { continue }
            let isRelative = old.link.target.hasPrefix("./") || old.link.target.hasPrefix("../")
            guard movedPath(file.path) != nil || (isRelative && newNotePath != notePath) else { continue }
            reachedBefore.append(movedPath(file.path) ?? file.path)
            let now = new.isMarkdown
                ? after.resolve(markdownPath: new.link.target, from: newNotePath, fallingBackToName: false)
                : after.resolve(new.link, from: newNotePath)
            reachedAfter.append(now?.path ?? "nothing")
        }
        return (reachedBefore, reachedAfter)
    }
}

@Suite struct LinkRewriterTests {
    private static let files = [
        "Bem-vindo.md": "",
        "Áreas/Saúde/Treino.md": "# Semana atual\n\nAgachamento ^carga\n",
        "Projetos/Roteiro do app.md": "# Fase 1\n",
        "Anexos/grafico cargas.png": "png",
    ]

    @Test func renamesWikilinksKeepingAliasHeadingAndEmbed() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Força")
        let note = """
        Veja [[Treino]], [[Treino|o treino]], [[Treino#Semana atual]] e [[treino#^carga|carga]].
        ![[Treino]] e ![[Treino#Semana atual]] e [[Áreas/Saúde/Treino]] e [[ Treino ]].
        | Nota | Link |
        | --- | --- |
        | a | [[Treino\\|treino]] |
        """
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        #expect(rewrite.text == """
        Veja [[Força]], [[Força|o treino]], [[Força#Semana atual]] e [[Força#^carga|carga]].
        ![[Força]] e ![[Força#Semana atual]] e [[Força]] e [[Força]].
        | Nota | Link |
        | --- | --- |
        | a | [[Força\\|treino]] |
        """)
        #expect(rewrite.linkCount == 9)
        let reached = rewriter.reachedPaths(note, rewritten: rewrite.text, notePath: "Bem-vindo.md")
        #expect(reached.after == reached.before)
    }

    @Test func rewritesMarkdownLinksWithSpaces() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Projetos/Roteiro do app.md", to: "Plano do app")
        let note = """
        [o roteiro](Projetos/Roteiro%20do%20app.md) e [a fase](Projetos/Roteiro%20do%20app.md#Fase%201 "Fase")
        [entre sinais](<Projetos/Roteiro do app.md>) e [solto](Roteiro%20do%20app.md)
        [web](https://example.com/Roteiro%20do%20app.md) e [aqui](#Fase%201)
        """
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        #expect(rewrite.text == """
        [o roteiro](Plano%20do%20app.md) e [a fase](Plano%20do%20app.md#Fase%201 "Fase")
        [entre sinais](<Plano do app.md>) e [solto](Plano%20do%20app.md)
        [web](https://example.com/Roteiro%20do%20app.md) e [aqui](#Fase%201)
        """)
        let reached = rewriter.reachedPaths(note, rewritten: rewrite.text, notePath: "Bem-vindo.md")
        #expect(reached.after == reached.before)
    }

    @Test func rewritesImagesAndEmbeddedAttachments() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Anexos/grafico cargas.png", to: "cargas")
        let note = "![gráfico](Anexos/grafico%20cargas.png) e ![[grafico cargas.png|300]]\n[![miniatura](Anexos/grafico%20cargas.png)](Projetos/Roteiro%20do%20app.md)"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        #expect(rewrite.text == "![gráfico](cargas.png) e ![[cargas.png|300]]\n[![miniatura](cargas.png)](Projetos/Roteiro%20do%20app.md)")
    }

    @Test func rewritesPropertyLinksInsideTheirQuotes() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Treino d'água")
        let note = """
        ---
        related: "[[Treino]]"
        outros:
          - '[[Treino|t]]'
          - "[[Bem-vindo]]"
        ---
        Corpo com [[Treino]].
        """
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        #expect(rewrite.text == """
        ---
        related: "[[Treino d'água]]"
        outros:
          - '[[Treino d''água|t]]'
          - "[[Bem-vindo]]"
        ---
        Corpo com [[Treino d'água]].
        """)
        #expect(rewrite.linkCount == 3)
        // The YAML still reads, with the new name in both properties.
        let properties = NoteMetadata(text: rewrite.text).links.filter(\.isProperty).map(\.target)
        #expect(properties.sorted() == ["Bem-vindo", "Treino d'água", "Treino d'água"])
    }

    @Test func leavesCodeUnresolvedLinksAndOtherFilesAlone() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Força")
        let note = "`[[Treino]]`\n\n```\n[[Treino]]\n```\n\n[[Inexistente]] e [[Bem-vindo]] e [[#Semana atual]]"
        #expect(rewriter.rewrite(note, notePath: "Bem-vindo.md") == nil)
    }

    @Test func renamingAFolderRewritesThePathsThroughIt() throws {
        let vault = try TemporaryVault(Self.files.merging(["Áreas/Saúde/Dieta.md": "[[../../Bem-vindo]] e [[Treino]]"]) { $1 })
        let rewriter = try vault.rename("Áreas/Saúde", to: "Corpo")
        let note = "[[Treino]] e [[Áreas/Saúde/Treino#Semana atual|semana]] e [roteiro](Projetos/Roteiro%20do%20app.md)"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        // A bare name no other file has stays bare, and still works.
        #expect(rewrite.text == "[[Treino]] e [[Treino#Semana atual|semana]] e [roteiro](Projetos/Roteiro%20do%20app.md)")
        // A note that moved with the folder keeps its links, which still reach the same files.
        #expect(rewriter.rewrite(try vault.text("Áreas/Corpo/Dieta.md"), notePath: "Áreas/Saúde/Dieta.md") == nil)
    }

    @Test func aNoteThatMovesFixesItsRelativeLinks() throws {
        let vault = try TemporaryVault(Self.files.merging(["Áreas/Saúde/Dieta.md": "", "Projetos/Fundo/.keep.md": ""]) { $1 })
        let settings = AppSettings(json: ["newLinkFormat": "relative"])
        let rewriter = try vault.move("Áreas/Saúde/Dieta.md", toFolder: "Projetos/Fundo", settings: settings)
        let note = "[[../../Bem-vindo]] e [[./Treino]] e [o app](../../Projetos/Roteiro%20do%20app.md)"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Áreas/Saúde/Dieta.md"))
        // `../../` from either folder reaches the vault folder, so only the link through `./` breaks.
        #expect(rewrite.text == "[[../../Bem-vindo]] e [[../../Áreas/Saúde/Treino]] e [o app](../../Projetos/Roteiro%20do%20app.md)")
        let reached = rewriter.reachedPaths(note, rewritten: rewrite.text, notePath: "Áreas/Saúde/Dieta.md")
        #expect(reached.after == reached.before)
    }

    @Test func followsTheLinkFormatButKeepsABareNameBare() throws {
        let vault = try TemporaryVault(Self.files)
        let settings = AppSettings(json: ["newLinkFormat": "absolute"])
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Força", settings: settings)
        let rewrite = try #require(rewriter.rewrite("[[Treino]] e [[Saúde/Treino]]", notePath: "Bem-vindo.md"))
        #expect(rewrite.text == "[[Força]] e [[Áreas/Saúde/Força]]")
    }

    @Test func writesThePathWhenTheNewNameIsTaken() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Bem-vindo")
        let note = "[[Treino]] e [[Bem-vindo]] e [[Treino.md]]"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Projetos/Roteiro do app.md"))
        #expect(rewrite.text == "[[Áreas/Saúde/Bem-vindo]] e [[Bem-vindo]] e [[Áreas/Saúde/Bem-vindo.md]]")
        let reached = rewriter.reachedPaths(note, rewritten: rewrite.text, notePath: "Projetos/Roteiro do app.md")
        #expect(reached.after == reached.before)
    }

    @Test func aNameAWikilinkCantHoldBecomesAMarkdownLink() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Treino #2")
        let note = "---\nrelated: \"[[Treino]]\"\n---\n[[Treino|o treino]] e ![[Treino#Semana atual]]"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        // The property link can't be a Markdown link, so it stays.
        #expect(rewrite.text == "---\nrelated: \"[[Treino]]\"\n---\n[o treino](Treino%20%232.md) e ![](Treino%20%232.md#Semana%20atual)")
    }

    @Test func itsEditsMakeTheSameTextInUTF16() throws {
        let vault = try TemporaryVault(Self.files)
        let rewriter = try vault.rename("Áreas/Saúde/Treino.md", to: "Força 💪")
        let note = "---\nrelated: \"[[Treino]]\"\n---\n👨‍👩‍👧 Veja [[Treino|o treino]] e 🏋️ ![[Treino#Semana atual]].\n[x](Áreas/Saúde/Treino.md)"
        let rewrite = try #require(rewriter.rewrite(note, notePath: "Bem-vindo.md"))
        #expect(rewrite.edits.count == 4)
        #expect(rewrite.edits.count == rewrite.linkCount)
        #expect(TextEdit.applying(rewrite.edits, to: note) == rewrite.text)
    }

    /// Two daily notes with one name. A bare link from a folder that has neither reaches the shorter path.
    static let dailyNotes = [
        "Pessoal/D/2026-11-23.md": "",
        "Trabalho/D/2026-11-23.md": "",
        "Tickets/T-1.md": "[[2026-11-23]]",
        "Trabalho/T/T-2.md": "[[2026-11-23]]",
    ]

    @Test func leavesALinkToAFileThatStayedWhenAnotherNowComesFirst() throws {
        let vault = try TemporaryVault(Self.dailyNotes)
        let rewriter = try vault.rename("Trabalho", to: "W")
        let link = WikiLink(target: "2026-11-23")
        // The renamed folder's daily note has the shorter path now, so the bare link reaches it.
        #expect(rewriter.before.resolve(link, from: "Tickets/T-1.md")?.path == "Pessoal/D/2026-11-23.md")
        #expect(rewriter.after.resolve(link, from: "Tickets/T-1.md")?.path == "W/D/2026-11-23.md")
        #expect(rewriter.rewrite("[[2026-11-23]]", notePath: "Tickets/T-1.md") == nil)

        // The same goes for a note that moved with the folder.
        #expect(rewriter.before.resolve(link, from: "Trabalho/T/T-2.md")?.path == "Pessoal/D/2026-11-23.md")
        #expect(rewriter.after.resolve(link, from: "W/T/T-2.md")?.path == "W/D/2026-11-23.md")
        #expect(rewriter.rewrite("[[2026-11-23]]", notePath: "Trabalho/T/T-2.md") == nil)
    }

    @Test func leavesAMarkdownLinkThatReachedItsFileOnlyByName() throws {
        let vault = try TemporaryVault(["A.md": "", "Real/Foo.md": "foo", "Z.md": ""])
        let rewriter = try vault.rename("Z.md", to: "Z2")
        // No file has the path `Gone/Foo.md`, so the link reaches `Real/Foo.md` by its name, before and after.
        #expect(rewriter.rewrite("See [foo](Gone/Foo.md) here.", notePath: "A.md") == nil)
    }
}

extension [VaultItem] {
    /// The tree as it would be after `move`, built in memory so a real vault can be checked without writing to it.
    func applying(_ move: FileMove, root: URL) -> [VaultItem] {
        map { item in
            let path = move.movedPath(item.path) ?? item.path
            return VaultItem(url: root.appending(path: path), path: path, kind: item.kind, children: item.children?.applying(move, root: root))
        }
    }
}

/// Moves files in a copy of a real vault in memory only, rewrites every note, and checks that each link still
/// reaches the file it reached. Only reads the vault.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: perfVault.path(percentEncoded: false))))
struct RealVaultLinkRewriteTests {
    let tree: [VaultItem]
    let texts: [String: String]

    init() throws {
        tree = try VaultScanner.scan(perfVault)
        var texts: [String: String] = [:]
        for file in tree.allFiles where file.kind == .note {
            texts[file.path] = try? NoteStore.loadUncoordinated(file.url).text
        }
        self.texts = texts
    }

    /// Rewrites every note for `move` and returns how many notes and links changed.
    private func check(_ move: FileMove) -> (notes: Int, links: Int) {
        let rewriter = LinkRewriter(move: move, before: LinkResolver(tree: tree), after: LinkResolver(tree: tree.applying(move, root: perfVault)))
        var notes = 0
        var links = 0
        for (path, text) in texts {
            guard let rewrite = rewriter.rewrite(text, notePath: path) else { continue }
            notes += 1
            links += rewrite.linkCount
            let reached = rewriter.reachedPaths(text, rewritten: rewrite.text, notePath: path)
            #expect(reached.after == reached.before, "\(path)")
        }
        return (notes, links)
    }

    /// The note most links point to.
    private var mostLinkedNote: String? {
        let resolver = LinkResolver(tree: tree)
        var counts: [String: Int] = [:]
        for (path, text) in texts {
            for link in NoteMetadata(text: text).links {
                if let file = resolver.resolve(link, from: path), file.kind == .note {
                    counts[file.path, default: 0] += 1
                }
            }
        }
        return counts.max { $0.value < $1.value }?.key
    }

    @Test func renamingTheMostLinkedNote() throws {
        let path = try #require(mostLinkedNote)
        let folder = FileOperations.parent(of: path)
        let destination = (folder.isEmpty ? "" : folder + "/") + "Renomeada.md"
        let clock = ContinuousClock()
        var changed = (notes: 0, links: 0)
        let elapsed = clock.measure { changed = check(FileMove(source: path, destination: destination)) }
        #expect(changed.links > 0)
        print("perf: renaming \(path) rewrote \(changed.links) links in \(changed.notes) of \(texts.count) notes in \(elapsed)")
    }

    @Test func renamingEachTopFolder() {
        for folder in tree where folder.kind == .folder {
            let changed = check(FileMove(source: folder.path, destination: folder.path + " renomeada"))
            print("perf: renaming \(folder.path) rewrote \(changed.links) links in \(changed.notes) notes")
        }
    }

    @Test func movingEachSecondLevelFolderToTheTop() {
        for folder in tree.flatMap({ $0.children ?? [] }) where folder.kind == .folder {
            let name = folder.url.lastPathComponent
            guard tree.item(atPath: name) == nil else { continue }
            let changed = check(FileMove(source: folder.path, destination: name))
            print("perf: moving \(folder.path) rewrote \(changed.links) links in \(changed.notes) notes")
        }
    }
}
