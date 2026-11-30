import Foundation
import Testing
@testable import VaultKit

@Suite struct NewNoteLocationTests {
    private func location(_ json: String) -> NewNoteLocation {
        NewNoteLocation(settings: Data(json.utf8))
    }

    @Test func readsObsidiansSetting() {
        #expect(location(#"{"newFileLocation": "root"}"#) == .vaultFolder)
        #expect(location(#"{"newFileLocation": "current"}"#) == .currentFolder)
        #expect(location(#"{"newFileLocation": "folder", "newFileFolderPath": "Inbox/Notas"}"#) == .folder("Inbox/Notas"))
        #expect(location(#"{"newFileLocation": "folder", "newFileFolderPath": "/Inbox/"}"#) == .folder("Inbox"))
    }

    @Test func defaultsToTheVaultFolder() {
        #expect(location("{}") == .vaultFolder)
        #expect(location("not json") == .vaultFolder)
        #expect(location(#"{"newFileLocation": "somewhere"}"#) == .vaultFolder)
        #expect(location(#"{"newFileLocation": "folder"}"#) == .vaultFolder)
        #expect(location(#"{"newFileLocation": "folder", "newFileFolderPath": ""}"#) == .vaultFolder)
        #expect(NewNoteLocation(vault: URL(filePath: "/nonexistent-vault")) == .vaultFolder)
    }

    @Test func readsTheSampleVault() {
        #expect(NewNoteLocation(vault: sampleVault) == .vaultFolder)
    }

    @Test func picksTheFolder() throws {
        let tree = try VaultScanner.scan(sampleVault)
        #expect(NewNoteLocation.vaultFolder.folder(currentFile: "Projetos/Roteiro do app.md", in: tree) == "")
        #expect(NewNoteLocation.currentFolder.folder(currentFile: "Áreas/Saúde/Treino.md", in: tree) == "Áreas/Saúde")
        #expect(NewNoteLocation.currentFolder.folder(currentFile: "Bem-vindo.md", in: tree) == "")
        #expect(NewNoteLocation.currentFolder.folder(currentFile: nil, in: tree) == "")
        #expect(NewNoteLocation.folder("Projetos").folder(currentFile: nil, in: tree) == "Projetos")
        // A folder that's gone, or a path that isn't a folder, falls back to the vault folder.
        #expect(NewNoteLocation.folder("Inbox").folder(currentFile: nil, in: tree) == "")
        #expect(NewNoteLocation.folder("Bem-vindo.md").folder(currentFile: nil, in: tree) == "")
    }
}

@Suite struct NewNoteNameTests {
    @Test func trimsTheNameAndDropsMarkdownsExtension() throws {
        #expect(try NewNoteName("  Nova ideia ").components == ["Nova ideia"])
        #expect(try NewNoteName("Nova ideia.md").components == ["Nova ideia"])
        #expect(try NewNoteName("Nova ideia.MD").components == ["Nova ideia"])
        #expect(try NewNoteName("Projetos / Nova ideia").components == ["Projetos", "Nova ideia"])
        #expect(try NewNoteName("Família 👨‍👩‍👧\n").components == ["Família 👨‍👩‍👧"])
        // Typed with `.md`, it names a note after all.
        #expect(try NewNoteName("Leituras.base.md").components == ["Leituras.base"])
    }

    @Test func goesInTheGivenFolderUnlessTheNameHasOne() throws {
        #expect(try NewNoteName("Nova ideia").path(in: "") == "Nova ideia.md")
        #expect(try NewNoteName("Nova ideia").path(in: "Inbox") == "Inbox/Nova ideia.md")
        #expect(try NewNoteName("Projetos/Nova ideia").path(in: "Inbox") == "Projetos/Nova ideia.md")
    }

    @Test func refusesNamesThatWouldBreakOrHideTheNote() {
        #expect(throws: NewNoteNameError.empty) { try NewNoteName("   ") }
        #expect(throws: NewNoteNameError.empty) { try NewNoteName(".md") }
        #expect(throws: NewNoteNameError.emptyFolder) { try NewNoteName("Projetos//Nova") }
        #expect(throws: NewNoteNameError.emptyFolder) { try NewNoteName("/Nova") }
        #expect(throws: NewNoteNameError.emptyFolder) { try NewNoteName("Projetos/") }
        #expect(throws: NewNoteNameError.emptyFolder) { try NewNoteName("../Nova") }
        #expect(throws: NewNoteNameError.startsWithDot) { try NewNoteName(".obsidian/Nova") }
        #expect(throws: NewNoteNameError.startsWithDot) { try NewNoteName(".oculta") }
        #expect(throws: NewNoteNameError.reservedCharacter(":")) { try NewNoteName("Reunião 10:30") }
        #expect(throws: NewNoteNameError.reservedCharacter("?")) { try NewNoteName("Por quê?") }
        #expect(throws: NewNoteNameError.controlCharacter) { try NewNoteName("Nova\nideia") }
        #expect(throws: NewNoteNameError.controlCharacter) { try NewNoteName("Projetos/Nova\tideia") }
        #expect(throws: NewNoteNameError.baseExtension) { try NewNoteName("Leituras.base") }
        #expect(throws: NewNoteNameError.baseExtension) { try NewNoteName("Saúde/Exames.BASE") }
    }

    @Test func createsTheNoteAndItsFolders() throws {
        let vault = try copyOfSampleVault()
        defer { try? FileManager.default.removeItem(at: vault) }

        let url = vault.appending(path: try NewNoteName("Novos/Mais um/Nota").path(in: ""))
        try NoteStore.createNote(at: url)
        #expect(try Data(contentsOf: url).isEmpty)

        // An existing note is never replaced.
        let existing = vault.appending(path: "Bem-vindo.md")
        let before = try Data(contentsOf: existing)
        #expect(throws: (any Error).self) { try NoteStore.createNote(at: existing) }
        #expect(try Data(contentsOf: existing) == before)
    }
}
