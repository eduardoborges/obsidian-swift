import Foundation
import Testing
@testable import VaultKit

@Suite struct MissingNoteTests {
    private let tree: [VaultItem]

    init() throws {
        tree = try VaultScanner.scan(sampleVault)
    }

    private func path(_ target: String, from source: String? = "Áreas/Saúde/Treino.md", location: NewNoteLocation = .vaultFolder) throws(MissingNote.Problem) -> String {
        try MissingNote.path(forLinkTarget: target, from: source, location: location, in: tree)
    }

    @Test func putsABareNameWhereNewNotesGo() throws {
        #expect(try path("Nova ideia") == "Nova ideia.md")
        #expect(try path("Nova ideia", location: .currentFolder) == "Áreas/Saúde/Nova ideia.md")
        #expect(try path("Nova ideia", from: nil, location: .currentFolder) == "Nova ideia.md")
        #expect(try path("Nova ideia", location: .folder("Projetos")) == "Projetos/Nova ideia.md")
        // A setting's folder that doesn't exist puts the note in the vault folder.
        #expect(try path("Nova ideia", location: .folder("Inbox")) == "Nova ideia.md")
    }

    @Test func putsANoteInTheFoldersItsLinkGives() throws {
        #expect(try path("Rascunhos/Nova ideia", location: .currentFolder) == "Rascunhos/Nova ideia.md")
        #expect(try path("Rascunhos/2026/Nova ideia", location: .folder("Projetos")) == "Rascunhos/2026/Nova ideia.md")
        #expect(try path("/Nova ideia", location: .currentFolder) == "Nova ideia.md")
    }

    @Test func readsRelativeLinksFromTheSourceFolder() throws {
        #expect(try path("./Nova ideia", location: .folder("Projetos")) == "Áreas/Saúde/Nova ideia.md")
        #expect(try path("../Nova ideia") == "Áreas/Nova ideia.md")
        #expect(try path("../Exames/Nova", location: .currentFolder) == "Áreas/Exames/Nova.md")
        // `../` stops at the vault folder, which the link still names over the setting.
        #expect(try path("../../../Nova ideia", location: .currentFolder) == "Nova ideia.md")
        #expect(try path("./Nova ideia", from: "Bem-vindo.md", location: .folder("Projetos")) == "Nova ideia.md")
    }

    @Test func keepsTheMarkdownExtensionOnce() throws {
        #expect(try path("Nova ideia.md") == "Nova ideia.md")
        #expect(try path("Rascunhos/Nova ideia.MD") == "Rascunhos/Nova ideia.md")
    }

    @Test func refusesLinksToOtherKindsOfFile() {
        #expect(throws: MissingNote.Problem.notANote(extension: "png")) { try path("foto.png") }
        #expect(throws: MissingNote.Problem.notANote(extension: "base")) { try path("Leituras.base") }
        #expect(throws: MissingNote.Problem.notANote(extension: "PDF")) { try path("Anexos/exame.PDF") }
        #expect(throws: MissingNote.Problem.notANote(extension: "mp4")) { try path("../video.mp4") }
        #expect(throws: MissingNote.Problem.notANote(extension: "canvas")) { try path("Mapa.canvas") }
        #expect(throws: MissingNote.Problem.notANote(extension: "webp")) { try path("foto.webp") }
    }

    @Test func dotsInANameDontMakeAnExtension() throws {
        #expect(try path("Versão 1.16") == "Versão 1.16.md")
        #expect(try path("Dr. Silva") == "Dr. Silva.md")
        #expect(try path("Notas v1.2") == "Notas v1.2.md")
        #expect(try path("Café...") == "Café....md")
        // Only the formats Obsidian accepts make an extension, so names from tech and abbreviations stay notes.
        #expect(try path("Node.js") == "Node.js.md")
        #expect(try path("ASP.NET") == "ASP.NET.md")
        #expect(try path("Mr.Robot") == "Mr.Robot.md")
        #expect(try path("v1.2b") == "v1.2b.md")
        #expect(try path("e.g") == "e.g.md")
        #expect(try path("relatorio.xml") == "relatorio.xml.md")
    }

    @Test func refusesNamesObsidianCantStore() {
        #expect(throws: MissingNote.Problem.invalidName(.reservedCharacter(":"))) { try path("Reunião 10:30") }
        #expect(throws: MissingNote.Problem.invalidName(.reservedCharacter("\\"))) { try path("Rascunhos/a\\b") }
        #expect(throws: MissingNote.Problem.invalidName(.empty)) { try path("  ") }
        #expect(throws: MissingNote.Problem.invalidName(.startsWithDot)) { try path(".oculta") }
        #expect(throws: MissingNote.Problem.invalidName(.emptyFolder)) { try path("Rascunhos//Nova") }
    }

    /// Obsidian on macOS refuses only `\` and `:`. The characters Windows can't store go into the name.
    @Test func keepsCharactersOnlyWindowsRefuses() throws {
        #expect(try path("Rascunhos/Por quê?") == "Rascunhos/Por quê?.md")
        #expect(try path("A <b>") == "A <b>.md")
        #expect(try path("x*y") == "x*y.md")
        #expect(try path("\"Aspas\"") == "\"Aspas\".md")
    }

    @Test func readsTheNavigationFixturesMissingLinks() throws {
        #expect(try path("Rascunhos/Nota criada por link", from: "Navegação.md", location: .currentFolder) == "Rascunhos/Nota criada por link.md")
        #expect(throws: MissingNote.Problem.notANote(extension: "png")) { try path("foto-que-falta.png", from: "Navegação.md") }
    }

    @Test func createsTheNoteAndItsFolders() throws {
        let vault = try copyOfSampleVault()
        defer { try? FileManager.default.removeItem(at: vault) }

        let path = try MissingNote.path(forLinkTarget: "Rascunhos/2026/Nova ideia", from: "Bem-vindo.md", location: .vaultFolder, in: tree)
        try NoteStore.createNote(at: vault.appending(path: path))
        let created = try VaultScanner.scan(vault).item(atPath: path)
        #expect(created?.kind == .note)
        #expect(LinkResolver(tree: try VaultScanner.scan(vault)).resolve(WikiLink(target: "Rascunhos/2026/Nova ideia")) == created)
    }

    /// A click reaches the app as a `vault-link:` URL, so the name has to come back from it whole.
    @Test func createsANoteWhoseNameHoldsAQuestionMark() throws {
        let vault = try copyOfSampleVault()
        defer { try? FileManager.default.removeItem(at: vault) }

        let url = try #require(NoteLink.wiki(WikiLink(target: "Por quê? <rascunho>")).url)
        guard case .wiki(let link) = NoteLink(url: url) else {
            Issue.record("The link didn't come back from \(url)")
            return
        }
        let path = try MissingNote.path(forLinkTarget: link.target, from: "Bem-vindo.md", location: .vaultFolder, in: tree)
        #expect(path == "Por quê? <rascunho>.md")
        try NoteStore.createNote(at: vault.appending(path: path))
        let created = try VaultScanner.scan(vault).item(atPath: path)
        #expect(created?.kind == .note)
        #expect(LinkResolver(tree: try VaultScanner.scan(vault)).resolve(link) == created)
    }
}
