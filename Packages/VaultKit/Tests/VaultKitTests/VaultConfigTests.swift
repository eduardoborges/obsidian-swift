import Foundation
import Testing
@testable import VaultKit

/// An empty vault in a temporary folder with these files in its `.obsidian` folder.
func vaultWithSettings(_ files: [String: String]) throws -> URL {
    let vault = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
    let folder = VaultConfig.folder(inVault: vault)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, text) in files {
        try Data(text.utf8).write(to: folder.appending(path: name))
    }
    return vault
}

@Suite struct VaultConfigTests {
    @Test func takesObsidiansDefaultsWithoutSettings() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "VaultKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let config = VaultConfig(vault: vault)

        #expect(config == VaultConfig())
        #expect(config.newFileLocation == .root)
        #expect(config.attachmentFolderPath == "/")
        #expect(config.newLinkFormat == .shortest)
        #expect(config.useMarkdownLinks == false)
        #expect(config.alwaysUpdateLinks == nil)
        #expect(config.trashOption == .system)
        #expect(config.promptDelete)
        #expect(config.userIgnoreFilters.isEmpty)
        #expect(config.strictLineBreaks == false)
        #expect(config.foldHeading && config.foldIndent)
        #expect(config.propertiesInDocument == .visible)
        #expect(config.defaultViewMode == .source)
        #expect(config.livePreview)
        #expect(config.templates.dateFormat == "YYYY-MM-DD")
        #expect(config.templates.timeFormat == "HH:mm")
        #expect(config.dailyNotes.format == "YYYY-MM-DD")
        #expect(config.dailyNotes.folder.isEmpty)
        #expect(config.uniqueNotes.format == "YYYYMMDDHHmm")
        #expect(config.corePlugins.isEnabled(CorePlugins.dailyNotes))
        #expect(config.corePlugins.isEnabled(CorePlugins.templates))
        #expect(config.corePlugins.isEnabled(CorePlugins.bases))
        #expect(config.corePlugins.isEnabled("properties"))
        #expect(config.corePlugins.isEnabled("sync"))
        #expect(!config.corePlugins.isEnabled(CorePlugins.uniqueNotes))
    }

    /// The values Obsidian 1.15 falls back to for a key `app.json` doesn't have.
    @Test func defaultsEveryAppSettingLikeObsidian() {
        let obsidian: [String: JSONValue] = [
            "newFileLocation": .string("root"), "newFileFolderPath": .string("/"), "attachmentFolderPath": .string("/"),
            "newLinkFormat": .string("shortest"), "useMarkdownLinks": .bool(false), "trashOption": .string("system"),
            "promptDelete": .bool(true), "showUnsupportedFiles": .bool(false), "userIgnoreFilters": .strings([]),
            "readableLineLength": .bool(true), "strictLineBreaks": .bool(false), "spellcheck": .bool(true),
            "autoPairBrackets": .bool(true), "autoPairMarkdown": .bool(true), "autoConvertHtml": .bool(true),
            "showLineNumber": .bool(false),
            "showIndentGuide": .bool(true), "foldHeading": .bool(true), "foldIndent": .bool(true),
            "propertiesInDocument": .string("visible"), "defaultViewMode": .string("source"), "livePreview": .bool(true),
            "openBehavior": .string(""), "showInlineTitle": .bool(true),
        ]
        let defaults = AppSettings()
        for field in AppSettings.fields where field.key != "alwaysUpdateLinks" {
            #expect(field.value(defaults) == obsidian[field.key], "\(field.key)")
        }
        // Obsidian's default is false, which asks before updating links, like nil does here.
        #expect(defaults.alwaysUpdateLinks == nil)
    }

    @Test func readsEveryAppSetting() throws {
        let vault = try vaultWithSettings(["app.json": """
            {
              "newFileLocation": "folder",
              "newFileFolderPath": "Inbox/",
              "attachmentFolderPath": "./Anexos",
              "newLinkFormat": "relative",
              "useMarkdownLinks": true,
              "alwaysUpdateLinks": false,
              "trashOption": "local",
              "promptDelete": false,
              "showUnsupportedFiles": true,
              "userIgnoreFilters": ["Arquivo/", "/\\\\.excalidraw/"],
              "openBehavior": "daily",
              "readableLineLength": false,
              "strictLineBreaks": true,
              "spellcheck": true,
              "autoPairBrackets": false,
              "autoPairMarkdown": false,
              "autoConvertHtml": false,
              "showLineNumber": true,
              "showIndentGuide": false,
              "foldHeading": false,
              "foldIndent": false,
              "propertiesInDocument": "source",
              "defaultViewMode": "preview",
              "livePreview": false,
              "showInlineTitle": false,
              "vimMode": true
            }
            """])
        let app = VaultConfig(vault: vault).app

        #expect(app.newFileLocation == .folder)
        #expect(app.newFileFolderPath == "Inbox/")
        #expect(app.newNoteLocation == .folder("Inbox"))
        #expect(app.attachmentFolderPath == "./Anexos")
        #expect(app.newLinkFormat == .relative)
        #expect(app.useMarkdownLinks)
        #expect(app.alwaysUpdateLinks == false)
        #expect(app.trashOption == .local)
        #expect(!app.promptDelete)
        #expect(app.showUnsupportedFiles)
        #expect(app.userIgnoreFilters == ["Arquivo/", "/\\.excalidraw/"])
        #expect(app.openBehavior == "daily")
        #expect(app.excludedFiles.contains("Arquivo/x.md"))
        #expect(VaultConfig(vault: vault).isExcluded("Desenhos/a.excalidraw.md"))
        #expect(!app.readableLineLength)
        #expect(app.strictLineBreaks)
        #expect(app.spellcheck)
        #expect(!app.autoPairBrackets)
        #expect(!app.autoPairMarkdown)
        #expect(!app.autoConvertHtml)
        #expect(app.showLineNumber)
        #expect(!app.showIndentGuide)
        #expect(!app.foldHeading)
        #expect(!app.foldIndent)
        #expect(app.propertiesInDocument == .source)
        #expect(app.defaultViewMode == .preview)
        #expect(!app.livePreview)
        #expect(!app.showInlineTitle)
    }

    @Test func keepsTheDefaultForAValueOfTheWrongKind() {
        let app = AppSettings(json: [
            "newFileLocation": "somewhere",
            "useMarkdownLinks": "yes",
            "alwaysUpdateLinks": NSNull(),
            "userIgnoreFilters": NSNull(),
            "trashOption": 3,
        ])
        #expect(app == AppSettings())
    }

    @Test func readsTheSampleVault() {
        let config = VaultConfig(vault: sampleVault)
        #expect(config.alwaysUpdateLinks == true)
        #expect(config.newFileLocation == .root)
        #expect(config.propertyTypes == PropertyType.declared(inVault: sampleVault))
    }

    @Test func readsThePluginSettings() throws {
        let vault = try vaultWithSettings([
            "templates.json": #"{"folder": "📝 Templates/", "dateFormat": "DD/MM/YYYY", "timeFormat": ""}"#,
            "daily-notes.json": #"{"folder": "/Diário", "format": "", "template": "📝 Templates/Diário", "autorun": true}"#,
            "zk-prefixer.json": #"{"folder": "Zettel", "format": "YYYYMMDDHHmmss", "template": ""}"#,
            "types.json": #"{"types": {"nota": "number", "feito": "checkbox"}}"#,
        ])
        let config = VaultConfig(vault: vault)

        #expect(config.templates.folder == "📝 Templates")
        #expect(config.templates.dateFormat == "DD/MM/YYYY")
        #expect(config.templates.timeFormat == "HH:mm")
        #expect(config.dailyNotes.folder == "Diário")
        #expect(config.dailyNotes.format == "YYYY-MM-DD")
        #expect(config.dailyNotes.template == "📝 Templates/Diário")
        #expect(config.dailyNotes.autorun)
        #expect(config.uniqueNotes.folder == "Zettel")
        #expect(config.uniqueNotes.format == "YYYYMMDDHHmmss")
        #expect(config.uniqueNotes.template.isEmpty)
        #expect(config.propertyTypes == ["nota": .number, "feito": .checkbox])
    }

    @Test func readsCorePluginsAsAMapOrAList() throws {
        let map = VaultConfig(vault: try vaultWithSettings(["core-plugins.json": """
            {
              "daily-notes": false,
              "zk-prefixer": true
            }
            """])).corePlugins
        #expect(!map.isEnabled(CorePlugins.dailyNotes))
        #expect(map.isEnabled(CorePlugins.uniqueNotes))
        // Not in the file, so on as in a new vault.
        #expect(map.isEnabled(CorePlugins.templates))

        let list = VaultConfig(vault: try vaultWithSettings(["core-plugins.json": #"["daily-notes", "zk-prefixer"]"#])).corePlugins
        #expect(list.isEnabled(CorePlugins.dailyNotes))
        #expect(list.isEnabled(CorePlugins.uniqueNotes))
        #expect(!list.isEnabled(CorePlugins.templates))
        // Plugins newer than the array keep their default.
        #expect(list.isEnabled(CorePlugins.bases))
        #expect(list.isEnabled(CorePlugins.canvas))
        #expect(list.isEnabled("properties"))
    }

    @Test func excludesPathPrefixesAndPatterns() {
        let config = VaultConfig(app: {
            var app = AppSettings()
            app.userIgnoreFilters = ["Arquivo", "Sau\u{301}de/", #"/\.excalidraw\.md$/"#, "/[/", ""]
            return app
        }())

        #expect(config.isExcluded("Arquivo/2020/Nota.md"))
        #expect(config.isExcluded("Arquivo.md"))
        #expect(config.isExcluded("Arquivos/Nota.md"))
        #expect(!config.isExcluded("Projetos/Arquivo/Nota.md"))
        #expect(config.isExcluded("Saúde/Treino.md"))
        #expect(config.isExcluded("Desenhos/Plano.excalidraw.md"))
        #expect(!config.isExcluded("Desenhos/Plano.md"))
        #expect(!config.isExcluded("[/Nota.md"))
        #expect(!VaultConfig().isExcluded("Arquivo/Nota.md"))
    }

    @Test func matchesExcludedFilesLikeObsidian() {
        let excluded = ExcludedFiles(["arquivo/", " Lixo/ ", #"/\.EXCALIDRAW/"#, "   "])
        #expect(excluded.contains("Arquivo/x.md"))
        #expect(!excluded.contains("Arquivo.md"))
        #expect(excluded.contains("Lixo/x.md"))
        #expect(excluded.contains("Desenhos/a.excalidraw.md"))
        #expect(!excluded.contains("Nota.md"))
    }

    @Test func knowsTheFormatsObsidianAccepts() {
        #expect(FileFormat(path: "Notas/Ideia.md") == .markdown)
        #expect(FileFormat(path: "Leituras.base") == .base)
        #expect(FileFormat(path: "Mapa.canvas") == .canvas)
        #expect(FileFormat(path: "Anexos/foto.PNG") == .image)
        #expect(FileFormat(path: "aula.webm") == .video)
        #expect(FileFormat(path: "nota de voz.m4a") == .audio)
        #expect(FileFormat(path: "nota de voz.opus") == .audio)
        #expect(FileFormat(path: "nota de voz.oga") == .audio)
        #expect(FileFormat(path: "laudo.pdf") == .pdf)
        #expect(FileFormat(path: "dados.json") == nil)
        #expect(FileFormat(path: "LEIA-ME") == nil)
        #expect(FileFormat.acceptedExtensions.contains("3gp"))
        #expect(!FileFormat.isAccepted("notas.txt"))
    }
}
