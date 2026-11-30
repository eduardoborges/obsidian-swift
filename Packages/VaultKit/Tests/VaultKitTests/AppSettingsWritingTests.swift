import Foundation
import Testing
@testable import VaultKit

@Suite struct AppSettingsWritingTests {
    /// `app.json` as Obsidian writes it, with `JSON.stringify(settings, null, 2)`: no newline at the end.
    let obsidianFile = """
        {
          "alwaysUpdateLinks": true,
          "newFileLocation": "root",
          "pdfExportSettings": {
            "pageSize": "A4",
            "margin": "0"
          },
          "vimMode": false
        }
        """

    /// The text after changing what `text` holds with `change`.
    private func updating(_ text: String?, _ change: (inout AppSettings) -> Void) throws -> String? {
        let current = AppSettings(json: text.map { VaultConfig.jsonObject(in: Data($0.utf8)) } ?? [:])
        var updated = current
        change(&updated)
        let written = try current.json(updating: text, to: updated)
        if let written {
            #expect(AppSettings(json: VaultConfig.jsonObject(in: Data(written.utf8))) == updated)
        }
        return written
    }

    @Test func addsAKeyAfterTheLastOneAndKeepsTheRest() throws {
        #expect(try updating(obsidianFile) { $0.showLineNumber = true } == """
            {
              "alwaysUpdateLinks": true,
              "newFileLocation": "root",
              "pdfExportSettings": {
                "pageSize": "A4",
                "margin": "0"
              },
              "vimMode": false,
              "showLineNumber": true
            }
            """)
    }

    @Test func changesAValueInPlace() throws {
        #expect(try updating(obsidianFile) { $0.newFileLocation = .current } == obsidianFile.replacingOccurrences(
            of: #""newFileLocation": "root""#, with: #""newFileLocation": "current""#))
    }

    @Test func writesOnlyTheKeysThatChanged() throws {
        let file = #"{"newFileLocation":"root",  "useMarkdownLinks" : false}"#
        #expect(try updating(file) { $0.newFileLocation = .root } == file)
        #expect(try updating(file) { $0.useMarkdownLinks = true } == #"{"newFileLocation":"root",  "useMarkdownLinks" : true}"#)
        // A one-line object gets the new key on the same line, with the first key's colon.
        #expect(try updating(file) { $0.showLineNumber = true } == #"{"newFileLocation":"root",  "useMarkdownLinks" : false, "showLineNumber":true}"#)
    }

    @Test func fillsAnEmptyObjectTheWayObsidianWould() throws {
        // The vault this app was built for has `{}` in its app.json.
        #expect(try updating("{}") { $0.showLineNumber = true } == "{\n  \"showLineNumber\": true\n}")
        #expect(try updating(nil) { $0.trashOption = .local } == "{\n  \"trashOption\": \"local\"\n}")
        #expect(try updating(nil) { _ in } == nil)
    }

    /// Obsidian checks spelling unless `app.json` turns it off, so turning it off has to write the key.
    @Test func writesASettingTurnedAwayFromObsidiansDefault() throws {
        #expect(try updating("{}") { $0.spellcheck = false } == "{\n  \"spellcheck\": false\n}")
        #expect(try updating("{}") { $0.spellcheck = true } == "{}")
    }

    @Test func writesListsIndentedLikeJSONStringify() throws {
        let written = try updating(obsidianFile) { $0.userIgnoreFilters = ["Arquivo/", #"/\.tmp$/"#] }
        #expect(written?.hasSuffix("""
              "vimMode": false,
              "userIgnoreFilters": [
                "Arquivo/",
                "/\\\\.tmp$/"
              ]
            }
            """) == true)
        #expect(try updating(written) { $0.userIgnoreFilters = [] }?.hasSuffix("  \"userIgnoreFilters\": []\n}") == true)
    }

    @Test func escapesTextLikeJSONStringify() throws {
        let written = try updating("{}") { $0.newFileFolderPath = "📁 Pasta \"nova\"/Sub\\pasta\t1\u{01}" }
        #expect(written == "{\n  \"newFileFolderPath\": \"📁 Pasta \\\"nova\\\"/Sub\\\\pasta\\t1\\u0001\"\n}")
    }

    @Test func takesAnUnsetKeyOutWithItsComma() throws {
        let first = """
            {
              "alwaysUpdateLinks": true,
              "vimMode": false
            }
            """
        #expect(try updating(first) { $0.alwaysUpdateLinks = nil } == "{\n  \"vimMode\": false\n}")
        let last = """
            {
              "vimMode": false,
              "alwaysUpdateLinks": true
            }
            """
        #expect(try updating(last) { $0.alwaysUpdateLinks = nil } == "{\n  \"vimMode\": false\n}")
        #expect(try updating(#"{"alwaysUpdateLinks": true}"#) { $0.alwaysUpdateLinks = nil } == "{}")
        #expect(try updating(#"{"alwaysUpdateLinks": true, "alwaysUpdateLinks": false}"#) { $0.alwaysUpdateLinks = nil } == "{}")
    }

    @Test func keepsTheFilesLineEndings() throws {
        let crlf = "{\r\n  \"vimMode\": false\r\n}\r\n"
        #expect(try updating(crlf) { $0.showLineNumber = true } == "{\r\n  \"vimMode\": false,\r\n  \"showLineNumber\": true\r\n}\r\n")
        let tabs = "{\n\t\"vimMode\": false\n}\n"
        #expect(try updating(tabs) { $0.userIgnoreFilters = ["a"] } == "{\n\t\"vimMode\": false,\n\t\"userIgnoreFilters\": [\n\t\t\"a\"\n\t]\n}\n")
    }

    @Test func refusesAFileThatIsntAnObject() {
        #expect(throws: JSONObjectTextError.notAnObject) { try updating("[1, 2]") { $0.spellcheck = true } }
        #expect(throws: JSONObjectTextError.notAnObject) { try updating(#"{"vimMode": tru"#) { $0.spellcheck = true } }
    }

    @Test func updatesTheFileInTheVault() throws {
        let vault = try vaultWithSettings(["app.json": obsidianFile])
        let written = try AppSettings.update(inVault: vault) { $0.useMarkdownLinks = true }

        #expect(written.useMarkdownLinks)
        #expect(written.alwaysUpdateLinks == true)
        #expect(VaultConfig(vault: vault).app == written)
        let text = try String(contentsOf: AppSettings.file(inVault: vault), encoding: .utf8)
        #expect(text == obsidianFile.replacingOccurrences(of: "\"vimMode\": false\n", with: "\"vimMode\": false,\n  \"useMarkdownLinks\": true\n"))
    }

    @Test func createsTheSettingsFolderWhenTheVaultHasNone() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try AppSettings.update(inVault: vault) { $0.alwaysUpdateLinks = false }

        #expect(try String(contentsOf: AppSettings.file(inVault: vault), encoding: .utf8) == "{\n  \"alwaysUpdateLinks\": false\n}")
    }

    /// `JSONSerialization` reads UTF-16 and skips a byte order mark, so it takes both files for objects. The
    /// writer works on UTF-8 text with no mark and must refuse them rather than read past the end of the text.
    @Test func leavesAFileItCantEditInPlaceAlone() throws {
        let utf16 = try #require("{\n  \"vimMode\": true\n}".data(using: .utf16LittleEndian))
        let twoMarks = Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]) + Data(#"{"vimMode": true}"#.utf8)
        for data in [utf16, twoMarks] {
            let vault = try vaultWithSettings([:])
            let file = AppSettings.file(inVault: vault)
            try data.write(to: file)
            #expect(throws: JSONObjectTextError.notAnObject) {
                try AppSettings.update(inVault: vault) { $0.useMarkdownLinks = true }
            }
            #expect(try Data(contentsOf: file) == data)
        }
        #expect(throws: JSONObjectTextError.notAnObject) { try JSONObjectText(#"{"a": 1} {"b": 2}"#) }
        #expect(throws: JSONObjectTextError.notAnObject) { try JSONObjectText(#"{"a": "1}"#) }
    }

    /// A folder of Markdown files only becomes an Obsidian vault once a setting changes.
    @Test func leavesAVaultWithoutSettingsAloneWhenNothingChanges() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try AppSettings.update(inVault: vault) { $0.spellcheck = true }

        #expect(!FileManager.default.fileExists(atPath: VaultConfig.folder(inVault: vault).path(percentEncoded: false)))
    }

    /// Vaults can share one `app.json` through a symlink, and the change belongs in the shared file.
    @Test func writesThroughASymlinkedSettingsFile() throws {
        let vault = try vaultWithSettings([:])
        let shared = vault.appending(path: "shared-app.json")
        try Data(#"{"vimMode": false}"#.utf8).write(to: shared)
        let link = AppSettings.file(inVault: vault)
        try FileManager.default.createSymbolicLink(atPath: link.path(percentEncoded: false), withDestinationPath: "../shared-app.json")

        try AppSettings.update(inVault: vault) { $0.useMarkdownLinks = true }

        let type = try FileManager.default.attributesOfItem(atPath: link.path(percentEncoded: false))[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
        #expect(try String(contentsOf: shared, encoding: .utf8) == #"{"vimMode": false, "useMarkdownLinks": true}"#)
    }

    @Test func leavesABrokenFileAlone() throws {
        let vault = try vaultWithSettings(["app.json": "not json"])
        #expect(throws: JSONObjectTextError.notAnObject) {
            try AppSettings.update(inVault: vault) { $0.spellcheck = true }
        }
        #expect(try String(contentsOf: AppSettings.file(inVault: vault), encoding: .utf8) == "not json")
    }
}
