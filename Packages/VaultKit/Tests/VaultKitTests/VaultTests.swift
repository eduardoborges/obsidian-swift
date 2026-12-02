import Foundation
import Testing
@testable import VaultKit

/// `Fixtures/SampleVault`, shared with the app's snapshot script.
let sampleVault = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "../../../../Fixtures/SampleVault")
    .standardizedFileURL

/// A throwaway copy of the sample vault, for tests that write.
func copyOfSampleVault() throws -> URL {
    let copy = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
    try FileManager.default.copyItem(at: sampleVault, to: copy)
    return copy
}

@Suite struct ScannerTests {
    @Test func listsFoldersFirstAndSkipsHiddenEntries() throws {
        let tree = try VaultScanner.scan(sampleVault)
        #expect(tree.map(\.path) == [
            "Anexos", "Áreas", "Diário", "Leituras", "Modelos", "Projetos",
            "Bem-vindo.md", "Camadas.md", "Dobras e callouts.md", "Estante.base", "Fórmulas e diagramas.md", "Ideias soltas.md", "Imagens e anexos.md",
            "Leituras.base", "Navegação.md", "PDF e mídia.md", "Plano de estudos.md", "Rascunho vazio.md", "Sintaxe.md", "Tabelas.md", "Transclusão.md",
        ])
    }

    @Test func nestsChildrenWithRelativePaths() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let treino = try #require(tree.item(atPath: "Áreas/Saúde/Treino.md"))
        #expect(treino.kind == .note)
        #expect(treino.name == "Treino")
        #expect(treino.children == nil)

        let image = try #require(tree.item(atPath: "Anexos/grafico-cargas.png"))
        #expect(image.kind == .attachment)
        #expect(image.name == "grafico-cargas.png")
    }

    @Test func flattensFiles() throws {
        let files = try VaultScanner.scan(sampleVault).allFiles
        #expect(files.count == 43)
        #expect(!files.contains { $0.kind == .folder })
    }

    @Test func leavesOutFilesObsidianDoesNotAccept() throws {
        let files = try VaultScanner.scan(sampleVault, showsUnsupportedFiles: false).allFiles.map(\.path)
        #expect(!files.contains("Anexos/dados.csv"))
        // Images, PDFs, video and audio stay, whatever the case of their extension.
        #expect(files.contains("Anexos/grafico-cargas.png"))
        #expect(files.contains("Anexos/manual.pdf"))
        #expect(files.contains("Anexos/clipe.mkv"))
        #expect(files.contains("Anexos/nota de voz.m4a"))
        #expect(files.contains("Leituras.base"))
        #expect(files.contains("Projetos/Mapa do app.canvas"))
        #expect(files.count == 42)

        #expect(try VaultScanner.scan(sampleVault).allFiles.map(\.path).contains("Anexos/dados.csv"))
    }

    @Test func readsExtensionsInAnyCaseAndSkipsFilesWithout() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "Unsupported-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        for name in ["Foto.JPG", "Nota.MD", "LEIA-ME", "lista.txt", "dados.json", "feed.xml"] {
            try Data().write(to: vault.appending(path: name))
        }
        let tree = try VaultScanner.scan(vault, showsUnsupportedFiles: false)
        #expect(tree.map(\.path) == ["Foto.JPG", "Nota.MD"])
        #expect(tree.item(atPath: "Nota.MD")?.kind == .note)
    }

    @Test func skipsAFolderThatMovesDuringTheScan() async throws {
        let vault = try copyOfSampleVault()
        // Renames a folder back and forth, as a sync or a git checkout might while the app scans.
        let renaming = Task.detached {
            var (from, to) = (vault.appending(path: "Leituras"), vault.appending(path: "Leituras movida"))
            while !Task.isCancelled {
                if (try? FileManager.default.moveItem(at: from, to: to)) != nil {
                    swap(&from, &to)
                }
            }
        }
        defer { renaming.cancel() }

        var failures = 0
        for _ in 0..<500 {
            do {
                _ = try VaultScanner.scan(vault)
            } catch {
                failures += 1
            }
        }
        #expect(failures == 0)
    }

    @Test func failsWhenTheVaultIsGone() {
        #expect(throws: (any Error).self) {
            try VaultScanner.scan(FileManager.default.temporaryDirectory.appending(path: "No vault \(UUID().uuidString)"))
        }
    }
}

@Suite struct NoteStoreTests {
    @Test func savingUnchangedTextKeepsTheExactBytes() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Projetos/Roteiro do app.md")
        let original = try Data(contentsOf: url)

        let snapshot = try NoteStore.load(url)
        _ = try NoteStore.save(snapshot.text, to: url, replacing: snapshot)

        #expect(try Data(contentsOf: url) == original)
    }

    @Test func savesEdits() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")

        let snapshot = try NoteStore.load(url)
        let saved = try NoteStore.save(snapshot.text + "\nNova linha", to: url, replacing: snapshot)

        #expect(try String(contentsOf: url, encoding: .utf8) == snapshot.text + "\nNova linha")
        #expect(saved.text == snapshot.text + "\nNova linha")
    }

    @Test func refusesToOverwriteAChangeMadeElsewhere() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")

        let snapshot = try NoteStore.load(url)
        try Data("editado no Obsidian".utf8).write(to: url)

        #expect(throws: NoteStoreError.changedOnDisk) {
            try NoteStore.save("minha versão", to: url, replacing: snapshot)
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == "editado no Obsidian")
    }

    @Test func refusesToRecreateADeletedNote() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")

        let snapshot = try NoteStore.load(url)
        try FileManager.default.removeItem(at: url)

        #expect(throws: NoteStoreError.changedOnDisk) {
            try NoteStore.save("minha versão", to: url, replacing: snapshot)
        }
    }

    @Test func restoresTheExactBytesOfAnEarlierSnapshot() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")
        // Reading drops a byte order mark from the text, so only the snapshot's bytes can put it back.
        let original = Data([0xEF, 0xBB, 0xBF]) + Data("# Ideias\n".utf8)
        try original.write(to: url)

        let earlier = try NoteStore.load(url)
        let saved = try NoteStore.save(earlier.text + "Nova linha\n", to: url, replacing: earlier)
        let restored = try NoteStore.save(earlier, to: url, replacing: saved)

        #expect(try Data(contentsOf: url) == original)
        #expect(restored == earlier)
    }

    @Test func refusesToRestoreOverAChangeMadeElsewhere() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")

        let earlier = try NoteStore.load(url)
        let saved = try NoteStore.save("minha versão", to: url, replacing: earlier)
        try Data("editado no Obsidian".utf8).write(to: url)

        #expect(throws: NoteStoreError.changedOnDisk) {
            try NoteStore.save(earlier, to: url, replacing: saved)
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == "editado no Obsidian")
    }

    @Test func overwritesWhenTheUserKeepsTheirVersion() throws {
        let vault = try copyOfSampleVault()
        let url = vault.appending(path: "Ideias soltas.md")
        try Data("editado no Obsidian".utf8).write(to: url)

        let saved = try NoteStore.overwrite("minha versão", at: url)

        #expect(try String(contentsOf: url, encoding: .utf8) == "minha versão")
        #expect(try NoteStore.load(url) == saved)
    }

    @Test func loadsAnEmptyNote() throws {
        let snapshot = try NoteStore.load(sampleVault.appending(path: "Rascunho vazio.md"))
        #expect(snapshot.text.isEmpty)
    }

    @Test func rejectsBinaryFiles() {
        #expect(throws: NoteStoreError.notUTF8) {
            try NoteStore.load(sampleVault.appending(path: "Anexos/grafico-cargas.png"))
        }
    }
}

@Suite struct FrontmatterTests {
    @Test func findsTheBlockAndItsYAML() throws {
        let text = "---\ntags: [a]\n---\n# Title\n"
        let frontmatter = try #require(Frontmatter.find(in: text))
        #expect(text[frontmatter.yamlRange] == "tags: [a]\n")
        #expect(frontmatter.lineCount == 3)
        #expect(Frontmatter.body(of: text) == "# Title\n")
    }

    @Test func handlesWindowsLineEndings() throws {
        let text = "---\r\ntags: [a]\r\n---\r\nBody"
        #expect(Frontmatter.body(of: text) == "Body")
    }

    @Test func needsAClosingFence() {
        #expect(Frontmatter.find(in: "---\ntags: [a]\n# Title") == nil)
    }

    @Test func mustStartOnTheFirstLine() {
        #expect(Frontmatter.find(in: "\n---\ntags: [a]\n---\n") == nil)
    }

    /// When the visual editor shows its hint on an empty note.
    @Test func tellsWhenTheBodyIsEmpty() {
        #expect(Frontmatter.bodyIsEmpty(""))
        #expect(Frontmatter.bodyIsEmpty("---\ntags: [a]\n---\n"))
        #expect(Frontmatter.bodyIsEmpty("---\r\ntags: [a]\r\n---\r\n"))
        #expect(!Frontmatter.bodyIsEmpty("---\ntags: [a]\n---"))
        #expect(!Frontmatter.bodyIsEmpty("---\ntags: [a]\n---\nTexto"))
        #expect(!Frontmatter.bodyIsEmpty("---\ntags: [a]\n---\n\n"))
        #expect(!Frontmatter.bodyIsEmpty("Texto"))
        #expect(!Frontmatter.bodyIsEmpty("\n"))
    }
}

@Suite struct InlineScannerTests {
    @Test func parsesWikiLinkParts() {
        let pieces = InlineScanner.pieces(of: "ver [[Saúde/Treino#Semana atual|treino]] hoje")
        #expect(pieces == [
            .text("ver "),
            .match(.wikiLink(WikiLink(target: "Saúde/Treino", heading: "Semana atual", alias: "treino"))),
            .text(" hoje"),
        ])
    }

    @Test func showsTheSubpathAfterTheTarget() {
        #expect(WikiLink(target: "Treino", heading: "Semana atual").displayText == "Treino › Semana atual")
        #expect(WikiLink(target: "Treino", heading: "Plano#Semana 1").displayText == "Treino › Plano › Semana 1")
        #expect(WikiLink(target: "Treino", heading: "^resumo").displayText == "Treino › ^resumo")
        #expect(WikiLink(target: "", heading: "Plano#Semana 1").displayText == "Plano › Semana 1")
        #expect(WikiLink(target: "Treino", heading: "").displayText == "Treino")
        #expect(WikiLink(target: "Treino").displayText == "Treino")
        #expect(WikiLink(target: "Treino", alias: "academia").displayText == "academia")
    }

    @Test func keepsTheRawHeadingAndParsesItsSubpath() throws {
        let link = try #require(wikiLink(in: "[[Treino#Plano # Semana 1|semana]]"))
        #expect(link.heading == "Plano # Semana 1")
        #expect(link.subpath == .headings(["Plano", "Semana 1"]))
        #expect(link.alias == "semana")

        #expect(wikiLink(in: "[[Treino#^resumo]]")?.subpath == .block("resumo"))
        #expect(wikiLink(in: "[[#^resumo]]")?.subpath == .block("resumo"))
        #expect(wikiLink(in: "[[Treino#Plano#^resumo]]")?.subpath == .headings(["Plano", "^resumo"]))
        #expect(wikiLink(in: "[[#Plano]]")?.subpath == .headings(["Plano"]))
        #expect(wikiLink(in: "[[Treino#]]")?.subpath == nil)
        #expect(wikiLink(in: "[[Treino#^]]")?.subpath == nil)
        #expect(wikiLink(in: "[[Treino]]")?.subpath == nil)
    }

    @Test func readsAnEscapedPipeAsTheAliasSeparator() {
        // Inside a table the pipe is escaped, and the backslash belongs to neither side.
        #expect(wikiLink(in: "| [[Treino\\|academia]] |") == WikiLink(target: "Treino", alias: "academia"))
        #expect(wikiLink(in: "| [[Treino#Plano\\|plano]] |") == WikiLink(target: "Treino", heading: "Plano", alias: "plano"))
    }

    private func wikiLink(in text: String) -> WikiLink? {
        InlineScanner.matches(in: text).lazy.compactMap { match in
            if case .wikiLink(let link) = match.kind { link } else { nil }
        }.first
    }

    @Test func findsEmbeds() {
        let pieces = InlineScanner.pieces(of: "![[grafico-cargas.png]]")
        #expect(pieces == [.match(.wikiLink(WikiLink(target: "grafico-cargas.png", isEmbed: true)))])
    }

    @Test func findsNestedTagsOnlyAtWordStart() {
        let tags = InlineScanner.matches(in: "#guia/inicio e email#nao, #2026 nem #ideia-boa.").compactMap { match in
            if case .tag(let name) = match.kind { name } else { nil }
        }
        #expect(tags == ["guia/inicio", "ideia-boa"])
    }

    @Test func ignoresHeadingMarkers() {
        #expect(InlineScanner.matches(in: "## Fase 1").isEmpty)
    }
}

@Suite struct LinkResolverTests {
    let resolver: LinkResolver

    init() throws {
        resolver = LinkResolver(tree: try VaultScanner.scan(sampleVault))
    }

    @Test(arguments: [
        ("Roteiro do app", "Projetos/Roteiro do app.md"),
        ("roteiro DO app", "Projetos/Roteiro do app.md"),
        ("Saúde/Treino", "Áreas/Saúde/Treino.md"),
        ("Treino", "Áreas/Saúde/Treino.md"),
        ("2026-11-29", "Diário/2026-11-29.md"),
        ("grafico-cargas.png", "Anexos/grafico-cargas.png"),
        ("Bem-vindo.md", "Bem-vindo.md"),
    ])
    func resolvesWikiLinks(target: String, path: String) {
        #expect(resolver.resolve(WikiLink(target: target))?.path == path)
    }

    @Test func matchesDecomposedNames() {
        let decomposed = "Sau\u{301}de/Treino"
        #expect(resolver.resolve(WikiLink(target: decomposed))?.path == "Áreas/Saúde/Treino.md")
    }

    @Test func handlesEmojiFoldersLikeTheRealVault() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
        let diary = vault.appending(path: "🏠 Pessoal/📓 Diario")
        try FileManager.default.createDirectory(at: diary, withIntermediateDirectories: true)
        try Data("# Domingo".utf8).write(to: diary.appending(path: "2026-11-29.md"))
        try Data().write(to: vault.appending(path: "🏠 Pessoal/📸 Evidencias.md"))

        let tree = try VaultScanner.scan(vault)
        let resolver = LinkResolver(tree: tree)

        #expect(tree.allFiles.map(\.path).sorted() == ["🏠 Pessoal/📓 Diario/2026-11-29.md", "🏠 Pessoal/📸 Evidencias.md"])
        #expect(resolver.resolve(WikiLink(target: "2026-11-29"))?.path == "🏠 Pessoal/📓 Diario/2026-11-29.md")
        #expect(resolver.resolve(WikiLink(target: "📓 Diario/2026-11-29"))?.path == "🏠 Pessoal/📓 Diario/2026-11-29.md")
        #expect(resolver.resolve(WikiLink(target: "📸 Evidencias"))?.path == "🏠 Pessoal/📸 Evidencias.md")
    }

    @Test func leavesBrokenLinksUnresolved() {
        #expect(resolver.resolve(WikiLink(target: "Nota que não existe")) == nil)
    }

    @Test func resolvesMarkdownPaths() {
        #expect(resolver.resolve(markdownPath: "Projetos/Roteiro%20do%20app.md", from: "Bem-vindo.md")?.path
            == "Projetos/Roteiro do app.md")
        #expect(resolver.resolve(markdownPath: "https://obsidian.md", from: "Bem-vindo.md") == nil)
    }

    @Test func resolvesAMarkdownPathToAHeading() {
        #expect(resolver.resolve(markdownPath: "Áreas/Saúde/Treino.md#Semana%20atual", from: "Bem-vindo.md")?.path
            == "Áreas/Saúde/Treino.md")
        // A Markdown link to a heading in the same note points to that note, like `[[#Semana atual]]`.
        #expect(resolver.resolve(markdownPath: "#Semana%20atual", from: "Bem-vindo.md")?.path == "Bem-vindo.md")
    }
}

@Suite struct UncoordinatedLoadTests {
    @Test func readsTheSameSnapshotAsACoordinatedLoad() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "uncoordinated-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("\u{FEFF}# Nota\r\nTexto\r\n".utf8).write(to: file)
        #expect(try NoteStore.loadUncoordinated(file) == NoteStore.load(file))
    }

    @Test func rejectsBytesThatArentUTF8() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "uncoordinated-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([0xFF, 0xFE, 0x41]).write(to: file)
        #expect(throws: NoteStoreError.notUTF8) { try NoteStore.loadUncoordinated(file) }
    }
}

@Suite struct SymlinkScanTests {
    /// A vault with `Notas/Dia.md`, next to a folder outside it that holds `Fora.md`.
    private func makeVault() throws -> (root: URL, vault: URL, outside: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "SymlinkScan-\(UUID().uuidString)")
        let vault = root.appending(path: "Cofre")
        let outside = root.appending(path: "Externo")
        try FileManager.default.createDirectory(at: vault.appending(path: "Notas"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("dia".utf8).write(to: vault.appending(path: "Notas/Dia.md"))
        try Data("fora".utf8).write(to: outside.appending(path: "Fora.md"))
        return (root, vault, outside)
    }

    @Test func followsALinkToAFolder() throws {
        let (_, vault, outside) = try makeVault()
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Ligada"), withDestinationURL: outside)

        let tree = try VaultScanner.scan(vault)
        let folder = try #require(tree.item(atPath: "Ligada"))
        #expect(folder.kind == .folder)
        let note = try #require(tree.item(atPath: "Ligada/Fora.md"))
        #expect(note.kind == .note)
        #expect(try String(contentsOf: note.url, encoding: .utf8) == "fora")
        // Folders sort before files, links included.
        #expect(tree.map(\.path) == ["Ligada", "Notas"])
    }

    @Test func leavesOutLinksThatLeadBackUp() throws {
        let (_, vault, _) = try makeVault()
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/Cofre"), withDestinationURL: vault)
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/Eu"), withDestinationURL: vault.appending(path: "Notas"))

        let tree = try VaultScanner.scan(vault)
        #expect(tree.allFiles.map(\.path) == ["Notas/Dia.md"])
        #expect(tree.item(atPath: "Notas/Cofre") == nil)
        #expect(tree.item(atPath: "Notas/Eu") == nil)
    }

    @Test func leavesOutLinksBetweenTheVaultsOwnFolders() throws {
        let (_, vault, _) = try makeVault()
        // Obsidian ignores these, so `[[Dia]]` can't resolve to a second copy of the note.
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Atalho"), withDestinationURL: vault.appending(path: "Notas"))
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/Irmã"), withDestinationURL: URL(filePath: "../Atalho"))

        let tree = try VaultScanner.scan(vault)
        #expect(tree.allFiles.map(\.path) == ["Notas/Dia.md"])
        #expect(LinkResolver(tree: tree).resolve(WikiLink(target: "Dia"), from: "Atalho.md")?.path == "Notas/Dia.md")
    }

    @Test func leavesOutALinkToAFolderThatHoldsTheVault() throws {
        let (root, vault, _) = try makeVault()
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Acima"), withDestinationURL: root)

        let tree = try VaultScanner.scan(vault)
        // Following it would list the vault again and the folders beside it, like `Externo`.
        #expect(tree.allFiles.map(\.path) == ["Notas/Dia.md"])
    }

    @Test func followsOnlyTheFirstOfLinksThatOverlap() throws {
        let (_, vault, outside) = try makeVault()
        try FileManager.default.createDirectory(at: outside.appending(path: "Sub"), withIntermediateDirectories: false)
        try Data("sub".utf8).write(to: outside.appending(path: "Sub/Dentro.md"))
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "B"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "A"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/C"), withDestinationURL: outside.appending(path: "Sub"))

        let paths = try VaultScanner.scan(vault).allFiles.map(\.path)
        // `A` comes first by name, so `B`, to the same folder, and `Notas/C`, to a folder inside it, are left out.
        #expect(paths == ["A/Sub/Dentro.md", "A/Fora.md", "Notas/Dia.md"])
    }

    @Test func stopsAtLoopsThroughLinks() throws {
        let (root, vault, outside) = try makeVault()
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Ida"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: outside.appending(path: "Volta"), withDestinationURL: root)
        try FileManager.default.createSymbolicLink(at: outside.appending(path: "Eco"), withDestinationURL: outside)

        let paths = try VaultScanner.scan(vault).allFiles.map(\.path)
        #expect(paths == ["Ida/Fora.md", "Notas/Dia.md"])
    }

    @Test func skipsBrokenAndUnreadableLinks() throws {
        let (root, vault, outside) = try makeVault()
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Sumiu"), withDestinationURL: root.appending(path: "Nada"))
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Trancada"), withDestinationURL: outside)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: outside.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outside.path(percentEncoded: false)) }

        let tree = try VaultScanner.scan(vault)
        #expect(tree.map(\.path) == ["Notas"])
    }
}
