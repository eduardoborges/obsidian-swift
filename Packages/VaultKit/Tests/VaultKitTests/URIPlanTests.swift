import Foundation
import Testing
@testable import VaultKit

@Suite struct URIPlanTests {
    private static let root = URL(filePath: "/Users/me/Notas", directoryHint: .isDirectory)
    private let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!

    /// Notes and their text. Folders come from the paths.
    private var notes: [String: String] = [
        "Treino.md": "# Treino\n\n## Plano\n- agachamento\n\n## Log\n",
        "Projetos/Roteiro.md": "---\ntags: [app]\n---\n# Roteiro\n\n## Tasks\n- a\n",
        "Projetos/Untitled.md": "",
        "Diário/2026-11-29.md": "ontem\n",
        "Modelos/Diário.md": "---\ntags: [diario]\ndata: {{date:YYYY-MM-DD}}\n---\n# {{title}}\n\n## Log\n",
        "Anexos/foto.png": "",
    ]
    private var config = VaultConfig()
    private var clipboard: String?
    private var currentFile: String?

    /// 23:30 on the 30th in São Paulo, already the 1st in UTC.
    private let now = try! Date("2026-11-30T23:30:00-03:00", strategy: .iso8601)

    private func plan(_ link: String) throws -> URIPlan {
        try ObsidianURI(parsing: link).plan(in: context)
    }

    private var context: URIContext {
        let notes = notes
        let clipboard = clipboard
        return URIContext(
            vault: Self.root, tree: Self.tree(notes.keys), config: config, currentFile: currentFile, now: now,
            timeZone: saoPaulo, locale: Locale(identifier: "en_US_POSIX"),
            readNote: { notes[$0] }, clipboard: { clipboard }
        )
    }

    /// A tree with folders, without reading anything from disk.
    private static func tree(_ paths: some Sequence<String>) -> [VaultItem] {
        func items(_ paths: [[Substring]], prefix: String) -> [VaultItem] {
            let groups = Dictionary(grouping: paths) { String($0[0]) }
            return groups.keys.sorted().map { name in
                let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
                let rest = groups[name]!.filter { $0.count > 1 }.map { Array($0.dropFirst()) }
                if !rest.isEmpty {
                    return VaultItem(url: root.appending(path: path), path: path, kind: .folder, children: items(rest, prefix: path))
                }
                let kind: VaultItem.Kind = path.hasSuffix(".md") ? .note : .attachment
                return VaultItem(url: root.appending(path: path), path: path, kind: kind, children: nil)
            }
        }
        return items(paths.map { $0.split(separator: "/") }, prefix: "")
    }

    // MARK: open

    @Test func opensANoteAtItsHeading() throws {
        #expect(try plan("obsidian://open?vault=Notas&file=Treino%23Log") == .open(path: "Treino.md", subpath: .headings(["Log"])))
        #expect(try plan("obsidian://open?file=Projetos%2FRoteiro.md") == .open(path: "Projetos/Roteiro.md", subpath: nil))
        #expect(try plan("obsidian://open?file=Roteiro%23%5Ebloco") == .open(path: "Projetos/Roteiro.md", subpath: .block("bloco")))
        #expect(try plan("obsidian://vault/Notas/Projetos/Roteiro%23Tasks") == .open(path: "Projetos/Roteiro.md", subpath: .headings(["Tasks"])))
        #expect(try plan("obsidian://open?file=foto.png") == .open(path: "Anexos/foto.png", subpath: nil))
        #expect(try plan("obsidian://open?vault=Notas") == .showVault)
        #expect(try plan("obsidian://open?vault=notas&file=Treino") == .open(path: "Treino.md", subpath: nil))
    }

    @Test func opensAnAbsolutePathInsideTheVault() throws {
        #expect(try plan("obsidian:///Users/me/Notas/Projetos/Roteiro.md") == .open(path: "Projetos/Roteiro.md", subpath: nil))
        #expect(try plan("obsidian://open?path=%2FUsers%2Fme%2FNotas%2FTreino") == .open(path: "Treino.md", subpath: nil))
        // `path` wins over a `vault` that isn't open.
        #expect(try plan("obsidian://open?vault=Outro&path=%2FUsers%2Fme%2FNotas%2FTreino.md") == .open(path: "Treino.md", subpath: nil))
        #expect(throws: URIProblem.outsideVault("/Users/me/Outro/Nota.md")) { try plan("obsidian:///Users/me/Outro/Nota.md") }
        #expect(throws: URIProblem.outsideVault("/Users/me/Notas/../Segredo.md")) { try plan("obsidian:///Users/me/Notas/../Segredo.md") }
    }

    @Test func refusesAnotherVaultOrAMissingFile() {
        #expect(throws: URIProblem.vaultNotOpen("Outro")) { try plan("obsidian://open?vault=Outro&file=Treino") }
        #expect(throws: URIProblem.vaultID("ef6ca3e3b524d22f")) { try plan("obsidian://open?vault=ef6ca3e3b524d22f") }
        #expect(throws: URIProblem.fileNotFound("Nada")) { try plan("obsidian://open?file=Nada") }
        #expect(throws: URIProblem.noVault) {
            try ObsidianURI(parsing: "obsidian://open?file=Treino").plan(in: URIContext(vault: nil, tree: [], config: VaultConfig(), readNote: { _ in nil }))
        }
    }

    // MARK: new

    @Test func createsANoteWhereNewNotesGo() throws {
        #expect(try plan("obsidian://new?name=Ideia&content=Oi") == .write(NoteWrite(path: "Ideia.md", original: nil, text: "Oi"), opens: true))
        var plans = self
        plans.config.app.newFileLocation = .folder
        plans.config.app.newFileFolderPath = "Projetos"
        #expect(try plans.plan("obsidian://new?name=Ideia&silent") == .write(NoteWrite(path: "Projetos/Ideia.md", original: nil, text: ""), opens: false))
        plans.config.app.newFileLocation = .current
        plans.currentFile = "Diário/2026-11-29.md"
        #expect(try plans.plan("obsidian://new?name=Ideia") == .write(NoteWrite(path: "Diário/Ideia.md", original: nil, text: ""), opens: true))
        // `file` is a path from the vault folder, whatever the setting says.
        #expect(try plans.plan("obsidian://new?file=Inbox%2FIdeia") == .write(NoteWrite(path: "Inbox/Ideia.md", original: nil, text: ""), opens: true))
        #expect(try plan("obsidian://new?path=%2FUsers%2Fme%2FNotas%2FNova.md") == .write(NoteWrite(path: "Nova.md", original: nil, text: ""), opens: true))
    }

    @Test func spellsFoldersAsTheyAreOnDisk() throws {
        // The Mac's file system puts `projetos/Nova.md` in `Projetos`, so the plan names it that way.
        #expect(try plan("obsidian://new?file=projetos%2FNova&content=a") == .write(NoteWrite(path: "Projetos/Nova.md", original: nil, text: "a"), opens: true))
        #expect(try plan("obsidian://new?file=PROJETOS%2Fnovo%2FNota") == .write(NoteWrite(path: "Projetos/novo/Nota.md", original: nil, text: ""), opens: true))
        var plans = self
        plans.config.dailyNotes.folder = "diário"
        #expect(try plans.plan("obsidian://daily") == .write(NoteWrite(path: "Diário/2026-11-30.md", original: nil, text: ""), opens: true))
        // A folder name written decomposed, as some file systems store it, still matches.
        plans.config.dailyNotes.folder = "Dia\u{301}rio"
        #expect(try plans.plan("obsidian://daily") == .write(NoteWrite(path: "Diário/2026-11-30.md", original: nil, text: ""), opens: true))
    }

    @Test func numbersANameThatsTaken() throws {
        #expect(try plan("obsidian://new?file=Treino&content=x") == .write(NoteWrite(path: "Treino 1.md", original: nil, text: "x"), opens: true))
        var plans = self
        plans.config.app.newFileLocation = .folder
        plans.config.app.newFileFolderPath = "Projetos"
        #expect(try plans.plan("obsidian://new") == .write(NoteWrite(path: "Projetos/Untitled 1.md", original: nil, text: ""), opens: true))
    }

    @Test func appendsToANoteThatExists() throws {
        let original = notes["Projetos/Roteiro.md"]!
        let planned = try plan("obsidian://new?file=Projetos%2FRoteiro&append=true&heading=Tasks&spacing=newline&content=-%20b")
        #expect(planned == .write(NoteWrite(path: "Projetos/Roteiro.md", original: original, text: original + "- b\n"), opens: true))

        let merged = try plan("obsidian://new?file=Treino&append=true&content=---%0Atags%3A%20%5Bperna%5D%0A---%0AFeito")
        #expect(merged == .write(NoteWrite(
            path: "Treino.md", original: notes["Treino.md"],
            text: "---\ntags: [perna]\n---\n# Treino\n\n## Plano\n- agachamento\n\n## Log\n\nFeito"
        ), opens: true))
    }

    @Test func findsTheNoteToChangeAsALinkWould() throws {
        let original = notes["Projetos/Roteiro.md"]!
        let appended = URIPlan.write(NoteWrite(path: "Projetos/Roteiro.md", original: original, text: original + "\nx"), opens: true)
        #expect(try plan("obsidian://new?name=Roteiro&append=true&content=x") == appended)
        #expect(try plan("obsidian://new?file=Roteiro&append&content=x") == appended)
        #expect(try plan("obsidian://new?file=projetos%2Froteiro.md&overwrite=true&content=y")
            == .write(NoteWrite(path: "Projetos/Roteiro.md", original: original, text: "y"), opens: true))
        // A folder that doesn't hold the note makes a new one there, rather than changing the note elsewhere.
        #expect(try plan("obsidian://new?file=Inbox%2FRoteiro&append&content=x")
            == .write(NoteWrite(path: "Inbox/Roteiro.md", original: nil, text: "x"), opens: true))
        // Without append, prepend or overwrite, the link always makes a note.
        #expect(try plan("obsidian://new?name=Roteiro&content=x") == .write(NoteWrite(path: "Roteiro.md", original: nil, text: "x"), opens: true))
    }

    @Test func prependsAndOverwrites() throws {
        let prepended = try plan("obsidian://new?file=Diário%2F2026-11-29&prepend&content=primeiro")
        #expect(prepended == .write(NoteWrite(path: "Diário/2026-11-29.md", original: "ontem\n", text: "primeiro\n\nontem\n"), opens: true))
        let overwritten = try plan("obsidian://new?file=Diário%2F2026-11-29&overwrite=true&content=novo")
        #expect(overwritten == .write(NoteWrite(path: "Diário/2026-11-29.md", original: "ontem\n", text: "novo"), opens: true))
        // With no content, the link only opens the note.
        #expect(try plan("obsidian://new?file=Treino&append=true") == .open(path: "Treino.md", subpath: nil))
    }

    @Test func neverOverwritesANoteWithNothing() throws {
        let opened = URIPlan.open(path: "Treino.md", subpath: nil)
        #expect(try plan("obsidian://new?file=Treino&overwrite") == opened)
        #expect(try plan("obsidian://new?file=Treino&overwrite=true&content=") == opened)
        // A clipboard holding an image has no text.
        #expect(try plan("obsidian://new?file=Treino&overwrite=true&clipboard") == opened)

        var plans = self
        plans.config.dailyNotes.folder = "Diário"
        plans.notes["Diário/2026-11-30.md"] = "## Log\n- 9h\n"
        #expect(try plans.plan("obsidian://daily?overwrite=true") == .open(path: "Diário/2026-11-30.md", subpath: nil))
    }

    @Test func leavesANoteWithoutTheHeadingAlone() throws {
        #expect(throws: URIProblem.headingNotFound("Ideias", path: "Treino.md")) {
            try plan("obsidian://new?file=Treino&heading=Ideias&content=x")
        }
        // A note the link creates gets the heading.
        #expect(try plan("obsidian://new?file=Nova&heading=Ideias&content=x")
            == .write(NoteWrite(path: "Nova.md", original: nil, text: "## Ideias\nx"), opens: true))
    }

    @Test func refusesSpacingOnALinkThatOnlyMakesANote() {
        #expect(throws: URIProblem.spacingWithoutPlacement) { try plan("obsidian://new?name=Sp&spacing=inline&content=x") }
        #expect(throws: URIProblem.spacingWithoutPlacement) { try plan("obsidian://new?file=Treino&overwrite&spacing=newline&content=x") }
    }

    @Test func takesTheClipboardWhenAsked() throws {
        var plans = self
        plans.clipboard = "colado"
        #expect(try plans.plan("obsidian://new?name=Colado&clipboard&content=ignorado")
            == .write(NoteWrite(path: "Colado.md", original: nil, text: "colado"), opens: true))
    }

    @Test func refusesNamesANoteCantHave() {
        #expect(throws: URIProblem.notANote("Mapa.canvas")) { try plan("obsidian://new?file=Mapa.canvas") }
        #expect(throws: URIProblem.invalidName(.reservedCharacter(":"))) { try plan("obsidian://new?name=a%3Ab") }
        #expect(throws: URIProblem.invalidName(.emptyFolder)) { try plan("obsidian://new?file=..%2F..%2Fetc%2Fx") }
        #expect(throws: URIProblem.invalidName(.startsWithDot)) { try plan("obsidian://new?file=.obsidian%2Fapp") }
        #expect(throws: URIProblem.outsideVault("/tmp/x.md")) { try plan("obsidian://new?path=%2Ftmp%2Fx.md") }
    }

    // MARK: daily and unique

    @Test func createsTodaysNoteFromItsTemplate() throws {
        var plans = self
        plans.config.dailyNotes.folder = "Diário"
        plans.config.dailyNotes.template = "Modelos/Diário"
        let planned = try plans.plan("obsidian://daily?vault=Notas")
        // Named after the local day, though UTC has moved on.
        #expect(planned == .write(NoteWrite(
            path: "Diário/2026-11-30.md", original: nil,
            text: "---\ntags: [diario]\ndata: 2026-11-30\n---\n# 2026-11-30\n\n## Log\n"
        ), opens: true))

        let logged = try plans.plan("obsidian://daily?append=true&heading=Log&content=Liguei%20pro%20Sam")
        #expect(logged == .write(NoteWrite(
            path: "Diário/2026-11-30.md", original: nil,
            text: "---\ntags: [diario]\ndata: 2026-11-30\n---\n# 2026-11-30\n\n## Log\nLiguei pro Sam\n\n"
        ), opens: true))
    }

    @Test func fillsADailyTemplateWithTheDefaultFormats() throws {
        var plans = self
        plans.config.dailyNotes.format = "YYYY/MM/YYYY-MM-DD dddd"
        plans.config.dailyNotes.template = "Modelos/Hoje"
        plans.config.templates.dateFormat = "DD.MM.YY"
        plans.config.templates.timeFormat = "h:mm A"
        plans.notes["Modelos/Hoje.md"] = "---\ndata: {{date}}\n---\n# {{title}}\nàs {{time}}\n"
        // `{{date}}` stays a date the properties can read, and `{{title}}` is the whole name the format gives.
        #expect(try plans.plan("obsidian://daily") == .write(NoteWrite(
            path: "2026/11/2026-11-30 Monday.md", original: nil,
            text: "---\ndata: 2026-11-30\n---\n# 2026/11/2026-11-30 Monday\nàs 23:30\n"
        ), opens: true))
    }

    @Test func makesNoNoteFromATemplateThatIsGone() throws {
        var plans = self
        plans.config.dailyNotes.template = "Modelos/Sumiu"
        #expect(throws: URIProblem.templateNotFound("Modelos/Sumiu")) { try plans.plan("obsidian://daily") }
        plans.config.corePlugins = CorePlugins(json: ["zk-prefixer": true])
        plans.config.uniqueNotes.template = "Diário"
        #expect(throws: URIProblem.templateNotFound("Diário")) { try plans.plan("obsidian://unique") }
    }

    @Test func opensOrChangesTodaysNoteWhenItExists() throws {
        var plans = self
        plans.config.dailyNotes.folder = "Diário"
        plans.notes["Diário/2026-11-30.md"] = "## Log\n- 9h\n"
        #expect(try plans.plan("obsidian://daily") == .open(path: "Diário/2026-11-30.md", subpath: nil))
        #expect(try plans.plan("obsidian://daily?heading=Log&content=-%2010h&spacing=newline")
            == .write(NoteWrite(path: "Diário/2026-11-30.md", original: "## Log\n- 9h\n", text: "## Log\n- 9h\n- 10h\n"), opens: true))
        // Content goes at the end unless the link says prepend, and overwrite counts as append, as in Obsidian.
        let appended = URIPlan.write(NoteWrite(path: "Diário/2026-11-30.md", original: "## Log\n- 9h\n", text: "## Log\n- 9h\n\nx"), opens: true)
        #expect(try plans.plan("obsidian://daily?content=x") == appended)
        #expect(try plans.plan("obsidian://daily?overwrite=true&content=x") == appended)
        #expect(try plans.plan("obsidian://daily?prepend&content=x")
            == .write(NoteWrite(path: "Diário/2026-11-30.md", original: "## Log\n- 9h\n", text: "x\n\n## Log\n- 9h\n"), opens: true))
    }

    @Test func putsCoreNotesWhereNewNotesGoWithoutAFolder() throws {
        var plans = self
        plans.config.app.newFileLocation = .folder
        plans.config.app.newFileFolderPath = "Projetos"
        #expect(try plans.plan("obsidian://daily") == .write(NoteWrite(path: "Projetos/2026-11-30.md", original: nil, text: ""), opens: true))
        plans.notes["Projetos/2026-11-30.md"] = "hoje\n"
        #expect(try plans.plan("obsidian://daily") == .open(path: "Projetos/2026-11-30.md", subpath: nil))
        plans.config.corePlugins = CorePlugins(json: ["zk-prefixer": true])
        #expect(try plans.plan("obsidian://unique") == .write(NoteWrite(path: "Projetos/202611302330.md", original: nil, text: ""), opens: true))
    }

    @Test func needsThePluginsOn() throws {
        var plans = self
        plans.config.corePlugins = CorePlugins(json: ["daily-notes": false])
        #expect(throws: URIProblem.pluginOff("Daily notes")) { try plans.plan("obsidian://daily") }
        // The Unique note creator is off unless the vault turns it on.
        #expect(throws: URIProblem.pluginOff("Unique note creator")) { try plan("obsidian://unique") }
    }

    @Test func createsAUniqueNote() throws {
        var plans = self
        plans.config.corePlugins = CorePlugins(json: ["zk-prefixer": true])
        #expect(try plans.plan("obsidian://unique?content=Hello%20World")
            == .write(NoteWrite(path: "202611302330.md", original: nil, text: "Hello World"), opens: true))
        // As in Obsidian, the time moves on a minute while a file's name starts with it, in any folder.
        plans.notes["202611302330.md"] = ""
        plans.notes["Zettel/202611302331 Reunião.md"] = ""
        #expect(try plans.plan("obsidian://unique")
            == .write(NoteWrite(path: "202611302332.md", original: nil, text: ""), opens: true))
        // A folder in the format keeps the time, and the path is numbered as in Obsidian.
        plans.config.uniqueNotes.format = "YYYY/YYYYMMDDHHmm"
        plans.notes["2026/202611302330.md"] = ""
        #expect(try plans.plan("obsidian://unique")
            == .write(NoteWrite(path: "2026/202611302330 1.md", original: nil, text: ""), opens: true))
        plans.config.uniqueNotes.format = "[nota]"
        plans.notes["nota.md"] = ""
        #expect(throws: URIProblem.noUniqueName("[nota]")) { try plans.plan("obsidian://unique") }
    }

    // MARK: The rest

    @Test func plansTheOtherActions() throws {
        #expect(try plan("obsidian://search?vault=Notas&query=tag%3A%23app") == .search("tag:#app"))
        #expect(try plan("obsidian://search") == .search(""))
        #expect(try plan("obsidian://choose-vault") == .chooseVault)
        #expect(try plan("obsidian://hook-get-address") == .copyAddress)
        #expect(throws: URIProblem.vaultNotOpen("Outro")) { try plan("obsidian://search?vault=Outro&query=x") }
    }
}
