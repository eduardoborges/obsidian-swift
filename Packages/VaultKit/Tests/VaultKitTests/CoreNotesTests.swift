import Foundation
import Testing
@testable import VaultKit

@Suite struct CoreNotesTests {
    private let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!
    private let english = Locale(identifier: "en_US_POSIX")

    /// `text` is an ISO 8601 date and time with its offset, such as `2026-11-30T23:30:00-03:00`.
    private func date(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601)
    }

    @Test func namesTheDailyNoteInLocalTime() {
        let settings = DailyNoteSettings()
        // 23:30 in São Paulo is 02:30 the next day in UTC, and the note is still the local day's.
        #expect(CoreNotes.dailyNoteName(for: date("2026-11-30T23:30:00-03:00"), settings: settings, timeZone: saoPaulo, locale: english)
            == "2026-11-30")
        // Ten past midnight starts the next day's note.
        #expect(CoreNotes.dailyNoteName(for: date("2026-12-01T00:10:00-03:00"), settings: settings, timeZone: saoPaulo, locale: english)
            == "2026-12-01")
        #expect(CoreNotes.dailyNoteName(for: date("2026-11-30T23:59:59-03:00"), settings: settings, timeZone: .gmt, locale: english)
            == "2026-12-01")
    }

    @Test func putsTheDailyNoteInItsFolderAndFormat() {
        var settings = DailyNoteSettings()
        settings.folder = "Diário"
        settings.format = "YYYY/MM/YYYY-MM-DD dddd"
        let name = CoreNotes.dailyNoteName(for: date("2026-11-30T09:00:00-03:00"), settings: settings, timeZone: saoPaulo, locale: english)
        #expect(CoreNotes.path(name, in: settings.folder) == "Diário/2026/11/2026-11-30 Monday.md")
        settings.format = "D [de] MMMM"
        #expect(CoreNotes.dailyNoteName(
            for: date("2026-11-30T09:00:00-03:00"), settings: settings, timeZone: saoPaulo, locale: Locale(identifier: "pt_BR")
        ) == "30 de novembro")
    }

    @Test func namesUniqueNotesToTheMinute() {
        var settings = UniqueNoteSettings()
        #expect(CoreNotes.uniqueNoteName(for: date("2024-01-01T09:45:30-03:00"), settings: settings, timeZone: saoPaulo, locale: english)
            == "202401010945")
        settings.format = "YYYYMMDDHHmmss"
        #expect(CoreNotes.uniqueNoteName(for: date("2026-11-30T23:30:05-03:00"), settings: settings, timeZone: saoPaulo, locale: english)
            == "20261130233005")
    }

    @Test func movesAUniqueNameOnByTheFormatsSmallestUnit() {
        var settings = UniqueNoteSettings()
        let now = date("2026-11-30T23:30:00-03:00")
        let taken: Set<String> = ["202611302330", "202611302331"]
        #expect(CoreNotes.uniqueNoteName(for: now, settings: settings, timeZone: saoPaulo, locale: english, isTaken: taken.contains)
            == "202611302332")
        // A format to the hour moves an hour, here into the next day.
        settings.format = "YYYYMMDDHH"
        #expect(CoreNotes.uniqueNoteName(for: now, settings: settings, timeZone: saoPaulo, locale: english) { $0 == "2026113023" }
            == "2026120100")
    }

    @Test func usesTheDefaultLocationWhenThePluginNamesNoFolder() {
        var config = VaultConfig()
        let tree = [VaultItem(url: URL(filePath: "/v/Inbox"), path: "Inbox", kind: .folder, children: [])]
        #expect(CoreNotes.folder("Diário", config: config, tree: tree) == "Diário")
        #expect(CoreNotes.folder("", config: config, tree: tree) == "")
        config.app.newFileLocation = .folder
        config.app.newFileFolderPath = "Inbox"
        #expect(CoreNotes.folder("", config: config, tree: tree) == "Inbox")
        // With no file open, the open file's folder is the vault folder.
        config.app.newFileLocation = .current
        #expect(CoreNotes.folder("", config: config, tree: tree) == "")
    }

    @Test func numbersATakenPath() {
        let taken: Set<String> = ["Untitled.md", "Untitled 1.md", "Pasta/Nota.md"]
        #expect(CoreNotes.freePath(for: "Untitled.md", isTaken: taken.contains) == "Untitled 2.md")
        #expect(CoreNotes.freePath(for: "Pasta/Nota.md", isTaken: taken.contains) == "Pasta/Nota 1.md")
        #expect(CoreNotes.freePath(for: "Livre.md", isTaken: taken.contains) == "Livre.md")
    }
}

@Suite struct TemplateVariableTests {
    private let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!

    private func variables(at text: String = "2026-11-30T21:45:00-03:00", title: String = "Reunião") -> TemplateVariables {
        TemplateVariables(
            title: title, date: try! Date(text, strategy: .iso8601), timeZone: saoPaulo, locale: Locale(identifier: "pt_BR")
        )
    }

    @Test func fillsEveryVariable() {
        let filled = variables().expand("# {{title}}\n{{date}} {{time}}\n{{date:DD/MM/YYYY}} {{time:HH[h]mm}}")
        #expect(filled == "# Reunião\n2026-11-30 21:45\n30/11/2026 21h45")
    }

    @Test func readsNamesAsObsidianDoes() {
        // Case doesn't count, and spaces do.
        #expect(variables().expand("{{Title}} {{DATE}} {{ time }} {{ title }}") == "Reunião 2026-11-30 {{ time }} {{ title }}")
        #expect(variables().expand("[{{time: HH}}]") == "[ 21]")
        // An empty format takes the default.
        #expect(variables().expand("{{date:}}") == "2026-11-30")
    }

    @Test func leavesOtherBracesAlone() {
        #expect(variables().expand("{{author}} {title} {{title:x}} {{ date") == "{{author}} {title} {{title:x}} {{ date")
    }

    @Test func usesLocalTimeAroundMidnight() {
        // 23:50 in São Paulo is already the next day in UTC.
        #expect(variables(at: "2026-11-30T23:50:00-03:00").expand("{{date}} {{time}}") == "2026-11-30 23:50")
    }

    @Test func takesTheTemplateSettingsFormats() {
        var settings = TemplateSettings()
        settings.dateFormat = "DD.MM.YY"
        settings.timeFormat = "h:mm A"
        let filled = TemplateVariables(
            title: "x", date: try! Date("2026-11-30T21:45:00-03:00", strategy: .iso8601), settings: settings,
            timeZone: saoPaulo, locale: Locale(identifier: "en_US_POSIX")
        ).expand("{{date}} {{time}}")
        #expect(filled == "30.11.26 9:45 PM")
    }

    @Test func fillsVariablesInTheTemplatesProperties() {
        // The templates in the vault this app was built for put a variable in their properties.
        let template = "---\ndata: {{date:YYYY-MM-DD}}\nvalor: \n---\n%% notas %%\n"
        let filled = variables().expand(template)
        let (note, body) = Templates.insertion(of: filled, into: "---\ntitulo: X\n---\nTexto\n")
        #expect(note == "---\ntitulo: X\ndata: 2026-11-30\nvalor: \n---\nTexto\n")
        #expect(body == "%% notas %%\n")
    }
}

@Suite struct TemplateSelectionTests {
    private let template = "---\nstatus: novo\n---\nCorpo do modelo\n"

    /// Placed as the visual editor places it, or as the source editor does when `hidesMarkers` is false.
    private func place(
        _ caret: Int, length: Int = 0, in note: String, template: String? = nil, hidesMarkers: Bool = true
    ) -> (text: String, selection: NSRange) {
        let (merged, body) = Templates.insertion(of: template ?? self.template, into: note)
        let placed = Templates.bodyPlacement(
            of: body, at: NSRange(location: caret, length: length), in: note, merged: merged,
            hidesHeadingMarkers: hidesMarkers
        )
        return ((merged as NSString).replacingCharacters(in: placed.selection, with: placed.body), placed.selection)
    }

    @Test func putsTheBodyUnderPropertiesAddedToAnEmptyNote() {
        #expect(place(0, in: "").text == "---\nstatus: novo\n---\nCorpo do modelo\n")
    }

    @Test func putsTheBodyUnderPropertiesAddedAboveTheCaret() {
        #expect(place(0, in: "Texto").text == "---\nstatus: novo\n---\nCorpo do modelo\nTexto")
        // A caret in the text moves with it.
        #expect(place(5, in: "Texto\n").text == "---\nstatus: novo\n---\nTextoCorpo do modelo\n\n")
    }

    @Test func movesACaretInsideThePropertiesBelowThem() {
        let note = "---\ntitulo: X\n---\nTexto"
        #expect(place(5, in: note).text == "---\ntitulo: X\nstatus: novo\n---\nCorpo do modelo\nTexto")
        #expect(place(0, in: note).selection.location == ("---\ntitulo: X\nstatus: novo\n---\n" as NSString).length)
    }

    @Test func putsTheBodyOnALineOfItsOwnAfterPropertiesWithoutALineBreak() {
        // As another tool may write a note that has only properties.
        let note = "---\ntipo: nota\n---"
        let merged = "---\ntipo: nota\nstatus: novo\n---\nCorpo do modelo\n"
        #expect(place(0, in: note).text == merged)
        #expect(place((note as NSString).length, in: note).text == merged)
        #expect(place(8, in: note).text == merged)
        // A template without properties of its own, in the source editor.
        #expect(place((note as NSString).length, in: note, template: "## Pauta\n", hidesMarkers: false).text == note + "\n## Pauta\n")
        #expect(place(0, in: "---\r\ntipo: nota\r\n---", template: "Corpo").text == "---\r\ntipo: nota\r\n---\r\nCorpo")
    }

    @Test func keepsTheSelectionTheBodyReplaces() {
        let note = "---\ntitulo: X\n---\nTrocar isto"
        let placed = place(25, length: 4, in: note)
        #expect(placed.selection.length == 4)
        #expect(placed.text == "---\ntitulo: X\nstatus: novo\n---\nTrocar Corpo do modelo\n")
    }

    @Test func leavesTheCaretWhenNothingMerges() {
        let note = "---\nstatus: novo\n---\nTexto"
        let caret = (note as NSString).length
        #expect(place(caret, in: note).selection == NSRange(location: caret, length: 0))
    }

    @Test func putsTheBodyAboveAHeadingWhenTheCaretStartsItsText() {
        // Where the editor puts the caret when the note opens: past the hidden `# `.
        let note = "---\ntitulo: X\n---\n# Duna\n\nTexto\n"
        let caret = (note as NSString).range(of: "Duna").location
        #expect(place(caret, in: note).text == "---\ntitulo: X\nstatus: novo\n---\nCorpo do modelo\n# Duna\n\nTexto\n")
        #expect(place(2, in: "# Duna\n").text == "---\nstatus: novo\n---\nCorpo do modelo\n# Duna\n")
    }

    @Test func endsABodyThatGoesAboveAHeadingWithALineBreak() {
        let template = "---\nstatus: novo\n---\nCorpo"
        let note = "---\ntitulo: X\n---\n## Duna"
        let merged = "---\ntitulo: X\nstatus: novo\n---\nCorpo\n## Duna"
        #expect(place((note as NSString).range(of: "Duna").location, in: note, template: template).text == merged)
        #expect(place(0, in: note, template: template).text == merged)
        // Above text that isn't a heading, the body goes in as written.
        #expect(place(0, in: "Texto", template: template).text == "---\nstatus: novo\n---\nCorpoTexto")
    }

    @Test func putsTheBodyInAHeadingWhoseMarkerTheEditorShows() {
        #expect(place(3, in: "## Title\n", template: "Daily ", hidesMarkers: false).text == "## Daily Title\n")
        #expect(place(0, in: "## Title\n", template: "Daily ", hidesMarkers: false).text == "Daily \n## Title\n")
    }

    @Test func fillsAnEmptyHeading() {
        #expect(place(9, in: "Antes\n## ", template: "Daily ").text == "Antes\n## Daily ")
        #expect(place(9, in: "Antes\n## \nDepois", template: "Daily ").text == "Antes\n## Daily \nDepois")
    }

    @Test func endsABodyAboveAHeadingWithTheNotesLineBreak() {
        #expect(place(2, in: "# Q\r\nTexto\r\n", template: "T").text == "T\r\n# Q\r\nTexto\r\n")
    }

    @Test func leavesACaretInsideAHeadingOrACodeBlock() {
        let heading = "# Duna\n"
        #expect(place(4, in: heading).text == "---\nstatus: novo\n---\n# DuCorpo do modelo\nna\n")
        let code = "```\n# x\n```\n"
        let caret = (code as NSString).range(of: "x").location
        #expect(place(caret, in: code).text == "---\nstatus: novo\n---\n```\n# Corpo do modelo\nx\n```\n")
    }
}

@Suite struct TemplateListTests {
    @Test func listsTheNotesInTheFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "templates-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Modelos/Diário.md", "Modelos/Reunião.md", "Modelos/Sub/Projeto.md", "Modelos/imagem.png", "Nota.md"] {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let tree = try VaultScanner.scan(root)
        #expect(Templates.list(in: tree, folder: "Modelos").map(\.path) == ["Modelos/Diário.md", "Modelos/Reunião.md", "Modelos/Sub/Projeto.md"])
        #expect(Templates.list(in: tree, folder: "").isEmpty)
        #expect(Templates.list(in: tree, folder: "Nada").isEmpty)
        #expect(Templates.list(in: tree, folder: "Nota.md").isEmpty)

        let resolver = LinkResolver(tree: tree)
        #expect(Templates.file(named: "Modelos/Diário", resolver: resolver)?.path == "Modelos/Diário.md")
        #expect(Templates.file(named: "Modelos/Diário.md", resolver: resolver)?.path == "Modelos/Diário.md")
        // Obsidian takes the setting as a path only.
        #expect(Templates.file(named: "Projeto", resolver: resolver) == nil)
        #expect(Templates.file(named: "Modelos/imagem.png", resolver: resolver) == nil)
        #expect(Templates.file(named: "", resolver: resolver) == nil)
    }
}
