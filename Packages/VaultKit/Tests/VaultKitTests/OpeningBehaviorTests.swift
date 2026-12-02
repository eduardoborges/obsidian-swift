import Foundation
import Testing
@testable import VaultKit

@Suite struct OpeningBehaviorTests {
    private static let root = URL(filePath: "/Users/me/Notas", directoryHint: .isDirectory)

    private let tree: [VaultItem] = [
        VaultItem(url: root.appending(path: "Projetos"), path: "Projetos", kind: .folder, children: [
            VaultItem(url: root.appending(path: "Projetos/Roteiro.md"), path: "Projetos/Roteiro.md", kind: .note),
            VaultItem(url: root.appending(path: "Projetos/Mapa.canvas"), path: "Projetos/Mapa.canvas", kind: .canvas),
        ]),
        VaultItem(url: root.appending(path: "Início.md"), path: "Início.md", kind: .note),
        VaultItem(url: root.appending(path: "v1.2.md"), path: "v1.2.md", kind: .note),
    ]

    private let dailyNotesOn = CorePlugins(json: ["daily-notes": true])
    private let dailyNotesOff = CorePlugins(json: ["daily-notes": false])

    private func action(_ setting: String, showing text: String? = nil, plugins: CorePlugins? = nil) -> OpeningAction {
        OpeningBehavior(setting: setting).action(in: tree, corePlugins: plugins ?? dailyNotesOn, openNoteText: text)
    }

    @Test func readsAndWritesEverySetting() {
        let settings = ["", "new", "daily", "file:Projetos/Roteiro.md", "file:"]
        let behaviors: [OpeningBehavior] = [.lastOpened, .newNote, .dailyNote, .file("Projetos/Roteiro.md"), .file("")]
        #expect(settings.map(OpeningBehavior.init(setting:)) == behaviors)
        #expect(behaviors.map(\.setting) == settings)
        #expect(OpeningBehavior(setting: "weekly") == .lastOpened)
    }

    @Test func lastOpenedLeavesTheWindowAlone() {
        #expect(action("") == .none)
        #expect(action("", showing: "") == .none)
    }

    @Test func newNoteSkipsANoteWithNothingButProperties() {
        #expect(action("new") == .createNote)
        #expect(action("new", showing: "# Roteiro\n") == .createNote)
        #expect(action("new", showing: "") == .none)
        #expect(action("new", showing: " \n\n\t\n") == .none)
        #expect(action("new", showing: "---\ntags: [a]\n---\n\n") == .none)
        #expect(action("new", showing: "---\ntags: [a]\n---\ntexto") == .createNote)
    }

    @Test func dailyNoteNeedsItsPlugin() {
        #expect(action("daily") == .openDailyNote)
        #expect(action("daily", plugins: dailyNotesOff) == .none)
        #expect(action("daily", plugins: CorePlugins(json: nil)) == .openDailyNote)
    }

    @Test func fileOpensAnyFileTheVaultHas() {
        #expect(action("file:Projetos/Roteiro.md") == .open("Projetos/Roteiro.md"))
        #expect(action("file:Projetos/Mapa.canvas") == .open("Projetos/Mapa.canvas"))
        #expect(action("file:v1.2.md") == .open("v1.2.md"))
    }

    @Test func fileReadsThePathLikeObsidian() {
        // `.md` goes on a name without an extension, and the path is matched ignoring case.
        #expect(action("file:Projetos/Roteiro") == .open("Projetos/Roteiro.md"))
        #expect(action("file:projetos/ROTEIRO.md") == .open("Projetos/Roteiro.md"))
        #expect(action("file:/Projetos//Roteiro.md/") == .open("Projetos/Roteiro.md"))
        #expect(action("file:Projetos\\Roteiro.md") == .open("Projetos/Roteiro.md"))
        // A decomposed accent, as some keyboards type it.
        #expect(action("file:Ini\u{0301}cio") == .open("Início.md"))
        #expect(OpeningBehavior.filePath("Notas\u{00A0}soltas") == "Notas soltas.md")
        #expect(OpeningBehavior.filePath(".hidden") == ".hidden.md")
        #expect(OpeningBehavior.filePath("Nota.") == "Nota..md")
        // The last dot anywhere in the path starts an extension, as Obsidian reads it.
        #expect(OpeningBehavior.filePath("Notas/v1.2/Plano") == "Notas/v1.2/Plano")
        #expect(OpeningBehavior.filePath("Notas/.oculto") == "Notas/.oculto")
    }

    @Test func fileDoesNothingWithoutAFile() {
        #expect(action("file:") == .none)
        #expect(action("file:Projetos") == .none)
        #expect(action("file:Projetos/Sumiu.md") == .none)
    }

    @Test func autorunFromAnOlderObsidianOpensTheDailyNote() {
        var config = VaultConfig(corePlugins: dailyNotesOn)
        config.dailyNotes.autorun = true
        #expect(config.openingBehavior == .dailyNote)

        config.app.openBehavior = "new"
        #expect(config.openingBehavior == .newNote)

        config.app.openBehavior = ""
        config.corePlugins = dailyNotesOff
        #expect(config.openingBehavior == .lastOpened)

        config.corePlugins = dailyNotesOn
        config.dailyNotes.autorun = false
        #expect(config.openingBehavior == .lastOpened)
    }
}

@Suite struct DailyNoteAutorunTests {
    @Test func removesOnlyAutorun() throws {
        let vault = try vaultWithSettings(["daily-notes.json": """
            {
              "folder": "Diário",
              "autorun": true,
              "template": "Modelos/Diário"
            }
            """])
        try DailyNoteSettings.removeAutorun(inVault: vault)

        let file = VaultConfig.folder(inVault: vault).appending(path: "daily-notes.json")
        #expect(try String(contentsOf: file, encoding: .utf8) == """
            {
              "folder": "Diário",
              "template": "Modelos/Diário"
            }
            """)
        #expect(!VaultConfig(vault: vault).dailyNotes.autorun)
    }

    @Test func leavesAVaultWithoutAutorunAlone() throws {
        let text = #"{"folder": "Diário"}"#
        let vault = try vaultWithSettings(["daily-notes.json": text])
        try DailyNoteSettings.removeAutorun(inVault: vault)
        #expect(try String(contentsOf: VaultConfig.folder(inVault: vault).appending(path: "daily-notes.json"), encoding: .utf8) == text)

        let empty = try vaultWithSettings([:])
        try DailyNoteSettings.removeAutorun(inVault: empty)
        #expect(!FileManager.default.fileExists(atPath: VaultConfig.folder(inVault: empty).appending(path: "daily-notes.json").path(percentEncoded: false)))
    }
}
