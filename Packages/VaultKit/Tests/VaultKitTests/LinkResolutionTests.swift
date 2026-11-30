import Foundation
import Testing
@testable import VaultKit

/// Files at these vault paths, without reading anything from disk.
func vaultFiles(_ paths: [String]) -> [VaultItem] {
    paths.map { path in
        let kind: VaultItem.Kind = switch (path as NSString).pathExtension.lowercased() {
        case "md": .note
        case "base": .base
        default: .attachment
        }
        return VaultItem(url: URL(filePath: "/vault/\(path)"), path: path, kind: kind, children: nil)
    }
}

@Suite struct LinkResolutionTests {
    /// Two daily notes with the same name, one per journal, like a vault that keeps work and personal apart.
    let resolver = LinkResolver(tree: vaultFiles([
        "💼 Trabalho/📓 Diario/2026-10-09.md",
        "💼 Trabalho/📁 Projetos/Ata.md",
        "💼 Trabalho/Pauta.md",
        "🏠 Pessoal/📓 Diario/2026-10-09.md",
        "🏠 Pessoal/📓 Diario/2026-10-10.md",
        "Inbox.md",
    ]))

    private func resolve(_ target: String, heading: String? = nil, from source: String) -> String? {
        resolver.resolve(WikiLink(target: target, heading: heading), from: source)?.path
    }

    @Test func prefersFilesUnderTheSourcesFolder() {
        #expect(resolve("2026-10-09", from: "💼 Trabalho/Pauta.md") == "💼 Trabalho/📓 Diario/2026-10-09.md")
        #expect(resolve("2026-10-09", from: "🏠 Pessoal/📓 Diario/2026-10-10.md") == "🏠 Pessoal/📓 Diario/2026-10-09.md")
        #expect(resolve("📓 Diario/2026-10-09", from: "💼 Trabalho/Pauta.md") == "💼 Trabalho/📓 Diario/2026-10-09.md")
    }

    /// Obsidian looks only at whether a path starts with the source's folder, not at the folders the two share.
    /// From `💼 Trabalho/📁 Projetos`, neither daily note's path starts with that folder, so the shorter one wins,
    /// although the other one shares `💼 Trabalho`. The vault this app was built for has 119 such links.
    @Test func ignoresFoldersSharedAboveTheSourcesOwn() {
        #expect(resolve("2026-10-09", from: "💼 Trabalho/📁 Projetos/Ata.md") == "🏠 Pessoal/📓 Diario/2026-10-09.md")
        #expect(resolve("📓 Diario/2026-10-09", from: "💼 Trabalho/📁 Projetos/Ata.md") == "🏠 Pessoal/📓 Diario/2026-10-09.md")
    }

    @Test func breaksATieByTheShortestPathThenAlphabetically() {
        // From the vault folder every path starts with the source's folder, and 🏠 Pessoal is the shorter path.
        #expect(resolve("2026-10-09", from: "Inbox.md") == "🏠 Pessoal/📓 Diario/2026-10-09.md")
        #expect(resolver.resolve(WikiLink(target: "2026-10-09"))?.path == "🏠 Pessoal/📓 Diario/2026-10-09.md")

        let resolver = LinkResolver(tree: vaultFiles(["B/Nota.md", "A/Nota.md", "Fundo/Mais/Nota.md"]))
        #expect(resolver.resolve(WikiLink(target: "Nota"), from: "Inbox.md")?.path == "A/Nota.md")
    }

    /// JavaScript's `length`: the family emoji is one character but eight UTF-16 units.
    @Test func measuresPathsInUTF16Units() {
        let resolver = LinkResolver(tree: vaultFiles(["👨‍👩‍👧/Nota.md", "Abcdef/Nota.md"]))
        #expect(resolver.resolve(WikiLink(target: "Nota"), from: "X.md")?.path == "Abcdef/Nota.md")
    }

    @Test func comparesTheSourcesFolderAsPlainText() {
        let resolver = LinkResolver(tree: vaultFiles(["Trabalho antigo/Nota.md", "Outra/Nota.md"]))
        #expect(resolver.resolve(WikiLink(target: "Nota"), from: "Trabalho/Ata.md")?.path == "Trabalho antigo/Nota.md")
        #expect(resolver.resolve(WikiLink(target: "Nota"), from: "Lixo/Ata.md")?.path == "Outra/Nota.md")
    }

    @Test func matchesAPathEndingPartwayThroughAFolderName() {
        #expect(resolve("Diario/2026-10-09", from: "💼 Trabalho/Pauta.md") == "💼 Trabalho/📓 Diario/2026-10-09.md")
        #expect(resolve("Pessoal/📓 Diario/2026-10-10", from: "Inbox.md") == "🏠 Pessoal/📓 Diario/2026-10-10.md")
    }

    @Test func pointsAnEmptyTargetAtTheSourceNote() {
        #expect(resolve("", heading: "Pauta", from: "💼 Trabalho/📁 Projetos/Ata.md") == "💼 Trabalho/📁 Projetos/Ata.md")
        #expect(resolver.resolve(WikiLink(target: "", heading: "Pauta")) == nil)
    }

    @Test func resolvesRelativePathsFromTheSourceFolder() {
        let resolver = LinkResolver(tree: vaultFiles(["Nota.md", "A/Nota.md", "A/Sub/X.md", "C/X.md", "D/Ideia.md"]))
        func resolve(_ target: String, from source: String) -> String? {
            resolver.resolve(WikiLink(target: target), from: source)?.path
        }
        #expect(resolve("./Nota", from: "A/X.md") == "A/Nota.md")
        #expect(resolve("../Nota", from: "A/Sub/X.md") == "A/Nota.md")
        #expect(resolve("../../Nota", from: "A/Sub/X.md") == "Nota.md")
        #expect(resolve("./../Nota", from: "A/Sub/X.md") == "A/Nota.md")
        // `../` stops at the vault folder.
        #expect(resolve("../../../Nota", from: "A/Sub/X.md") == "Nota.md")
        #expect(resolve("../Nota", from: "X.md") == "Nota.md")
        // A path that misses goes on to the other steps, still from the folder it ended in.
        #expect(resolve("./Ideia", from: "X.md") == "D/Ideia.md")
        #expect(resolve("./Nota", from: "C/X.md") == nil)
        // Only the leading steps count, like in Obsidian.
        #expect(resolve("./Sub/../Nota", from: "A/X.md") == nil)
    }

    @Test func stopsAtTheVaultPathForATargetWithALeadingSlash() {
        let resolver = LinkResolver(tree: vaultFiles(["Áreas/Saúde/Treino.md"]))
        #expect(resolver.resolve(WikiLink(target: "/Áreas/Saúde/Treino"), from: "X.md")?.path == "Áreas/Saúde/Treino.md")
        #expect(resolver.resolve(WikiLink(target: "/Treino"), from: "X.md") == nil)
        #expect(resolver.resolve(WikiLink(target: "/Saúde/Treino"), from: "X.md") == nil)
    }

    @Test func letsAVaultPathWinOverACloserFile() {
        let resolver = LinkResolver(tree: vaultFiles(["A.md", "Pasta/A.md", "Pasta/B.md"]))
        #expect(resolver.resolve(WikiLink(target: "A"), from: "Pasta/B.md")?.path == "A.md")
        #expect(resolver.resolve(markdownPath: "A.md", from: "Pasta/B.md")?.path == "A.md")
        #expect(resolver.resolve(WikiLink(target: "Pasta/A"), from: "B.md")?.path == "Pasta/A.md")
        #expect(resolver.resolve(WikiLink(target: "/Pasta/A"), from: "B.md")?.path == "Pasta/A.md")
    }

    @Test func prefersANoteToAFileWithoutAnExtension() {
        let resolver = LinkResolver(tree: vaultFiles(["Leia-me", "Leia-me.md"]))
        #expect(resolver.resolve(WikiLink(target: "Leia-me"), from: "X.md")?.path == "Leia-me.md")
    }

    @Test func resolvesMarkdownLinksLikeWikilinks() {
        let resolver = LinkResolver(tree: vaultFiles(["Pasta/Nota nova.md", "Outra/Nota.md", "Anexos/foto 1.png", "100%.md"]))
        func resolve(_ destination: String, from source: String = "Pasta/X.md") -> String? {
            resolver.resolve(markdownPath: destination, from: source)?.path
        }
        #expect(resolve("Nota%20nova") == "Pasta/Nota nova.md")
        #expect(resolve("Nota%20nova.md#Fase%201") == "Pasta/Nota nova.md")
        #expect(resolve("../Outra/Nota.md") == "Outra/Nota.md")
        #expect(resolve("Anexos/foto%201.png") == "Anexos/foto 1.png")
        #expect(resolve("100%.md") == "100%.md")
        #expect(resolve("#Fase%201", from: "Pasta/Nota nova.md") == "Pasta/Nota nova.md")
        #expect(resolve("https://obsidian.md") == nil)
        #expect(resolve("obsidian://open?file=Nota") == nil)
    }

    @Test func fallsBackToTheNameForAMarkdownPathThatMovedButNotForAWikilink() {
        let resolver = LinkResolver(tree: vaultFiles(["Novo lugar/Nota.md"]))
        #expect(resolver.resolve(markdownPath: "Lugar%20antigo/Nota.md", from: "X.md")?.path == "Novo lugar/Nota.md")
        #expect(resolver.resolve(markdownPath: "../Lugar%20antigo/Nota.md", from: "A/X.md")?.path == "Novo lugar/Nota.md")
        #expect(resolver.resolve(WikiLink(target: "Lugar antigo/Nota"), from: "X.md") == nil)
    }

    @Test func splitsAMarkdownDestination() throws {
        let destination = try #require(MarkdownLinkDestination("Pasta/Nota%20nova.md#Fase%201#Semana%202"))
        #expect(destination.path == "Pasta/Nota nova.md")
        #expect(destination.heading == "Fase 1#Semana 2")
        #expect(destination.subpath == .headings(["Fase 1", "Semana 2"]))
        #expect(MarkdownLinkDestination("Nota.md#%5Eresumo")?.subpath == .block("resumo"))
        #expect(MarkdownLinkDestination("Nota.md")?.heading == nil)
        #expect(MarkdownLinkDestination("https://obsidian.md") == nil)
    }

    @Test func resolvesIndexedLinksFromTheNoteThatHoldsThem() {
        let links = OutgoingLink.links(in: "[[2026-10-09]] e [x](2026-10-09.md)", at: "💼 Trabalho/Pauta.md", resolver: resolver)
        #expect(links.map { $0.file?.path } == ["💼 Trabalho/📓 Diario/2026-10-09.md"])
        #expect(links.first?.mentions.count == 2)
    }

    @Test func writesABareNameOnlyWhenNoOtherFileHasIt() throws {
        let tree = vaultFiles(["💼 Trabalho/📓 Diario/2026-10-09.md", "🏠 Pessoal/📓 Diario/2026-10-09.md", "Inbox.md", "Anexos/foto.png"])
        let resolver = LinkResolver(tree: tree)
        #expect(resolver.linkTarget(for: tree[0]) == "💼 Trabalho/📓 Diario/2026-10-09")
        #expect(resolver.linkTarget(for: tree[1]) == "🏠 Pessoal/📓 Diario/2026-10-09")
        #expect(resolver.linkTarget(for: tree[2]) == "Inbox")
        #expect(resolver.linkTarget(for: tree[3]) == "foto.png")
    }
}
