import Foundation

/// A vault's Obsidian settings, read from its `.obsidian` folder. A missing or unreadable file, and a missing
/// key or one of the wrong type, take Obsidian's default.
///
/// The `app.json` settings read as properties of the config itself: `config.useMarkdownLinks`.
@dynamicMemberLookup
public struct VaultConfig: Equatable, Sendable {
    /// `.obsidian/app.json`: the Editor and Files and links settings.
    public var app: AppSettings
    /// `.obsidian/types.json`: the type picked for each property.
    public var propertyTypes: [String: PropertyType]
    /// `.obsidian/templates.json`.
    public var templates: TemplateSettings
    /// `.obsidian/daily-notes.json`.
    public var dailyNotes: DailyNoteSettings
    /// `.obsidian/zk-prefixer.json`, the Unique note creator's settings.
    public var uniqueNotes: UniqueNoteSettings
    /// `.obsidian/core-plugins.json`.
    public var corePlugins: CorePlugins

    public init(
        app: AppSettings = AppSettings(),
        propertyTypes: [String: PropertyType] = [:],
        templates: TemplateSettings = TemplateSettings(),
        dailyNotes: DailyNoteSettings = DailyNoteSettings(),
        uniqueNotes: UniqueNoteSettings = UniqueNoteSettings(),
        corePlugins: CorePlugins = CorePlugins()
    ) {
        self.app = app
        self.propertyTypes = propertyTypes
        self.templates = templates
        self.dailyNotes = dailyNotes
        self.uniqueNotes = uniqueNotes
        self.corePlugins = corePlugins
    }

    /// Reads every settings file of the vault at `root`.
    public init(vault root: URL) {
        let folder = Self.folder(inVault: root)
        let object = { (name: String) in Self.jsonObject(at: folder.appending(path: name)) }
        self.init(
            app: AppSettings(json: object("app.json")),
            propertyTypes: PropertyType.declared(inVault: root),
            templates: TemplateSettings(json: object("templates.json")),
            dailyNotes: DailyNoteSettings(json: object("daily-notes.json")),
            uniqueNotes: UniqueNoteSettings(json: object("zk-prefixer.json")),
            corePlugins: CorePlugins(json: (try? Data(contentsOf: folder.appending(path: "core-plugins.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) })
        )
    }

    public subscript<Value>(dynamicMember keyPath: KeyPath<AppSettings, Value>) -> Value {
        app[keyPath: keyPath]
    }

    /// Whether Excluded files hides `path` from search and ranks it last in suggestions.
    public func isExcluded(_ path: String) -> Bool {
        app.excludedFiles.contains(path)
    }

    /// The vault's `.obsidian` folder. Obsidian can use another name, but this app reads only the default one.
    public static func folder(inVault root: URL) -> URL {
        root.appending(path: ".obsidian")
    }

    static func jsonObject(at url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return jsonObject(in: data)
    }

    static func jsonObject(in data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

/// The settings Obsidian keeps in `.obsidian/app.json`, under Editor and Files and links.
///
/// Obsidian writes a key there only once it differs from the default, so most vaults hold few of them. The
/// key names and defaults are the ones Obsidian 1.15 ships with, which it falls back to for a missing key.
/// "Help:" marks the defaults that help.obsidian.md states too.
public struct AppSettings: Equatable, Sendable {
    public enum NewFileLocation: String, CaseIterable, Sendable {
        /// The vault folder.
        case root
        /// The folder of the open file.
        case current
        /// `newFileFolderPath`.
        case folder
    }

    public enum LinkFormat: String, CaseIterable, Sendable {
        /// The file's name, or its vault path when another file has the same name.
        case shortest
        /// The path from the linking note's folder.
        case relative
        /// The path from the vault folder.
        case absolute
    }

    public enum TrashOption: String, CaseIterable, Sendable {
        /// The system trash.
        case system
        /// The vault's `.trash` folder.
        case local
        /// Deleted for good.
        case none
    }

    public enum PropertiesInDocument: String, CaseIterable, Sendable {
        case visible, hidden
        /// As YAML in the text.
        case source
    }

    public enum ViewMode: String, CaseIterable, Sendable {
        /// Editing view.
        case source
        /// Reading view.
        case preview
    }

    // MARK: Files and links

    public var newFileLocation = NewFileLocation.root
    /// The folder for new notes when `newFileLocation` is `folder`, as written in the setting. Empty or `/` is the
    /// vault folder. `newNoteLocation` reads both settings.
    public var newFileFolderPath = "/"
    /// Where new attachments go. Help: the vault folder (`/`) by default. `./` is the open note's folder, and
    /// `./name` a folder inside it.
    public var attachmentFolderPath = "/"
    public var newLinkFormat = LinkFormat.shortest
    /// Help: off by default, so new links are wikilinks.
    public var useMarkdownLinks = false
    /// Nil when `app.json` doesn't say, which Obsidian reads as false. Only true updates links after a rename
    /// without asking. False and nil both mean ask first, and Obsidian's Always update button writes true.
    public var alwaysUpdateLinks: Bool?
    /// Help: the system trash by default.
    public var trashOption = TrashOption.system
    public var promptDelete = true
    public var showUnsupportedFiles = false
    /// Excluded files: path prefixes such as `Arquivo/`, or regular expressions between slashes.
    public var userIgnoreFilters: [String] = [] {
        didSet { excludedFiles = ExcludedFiles(userIgnoreFilters) }
    }
    /// `userIgnoreFilters` with their patterns compiled once, since suggestions check every file as you type.
    public private(set) var excludedFiles = ExcludedFiles([])
    // Obsidian keeps the switch for `obsidian://` callbacks on each device, outside the vault, so it isn't here.

    /// What opens with the vault: empty for the files open last time, `new` for a new note, `daily` for today's
    /// daily note, or `file:` and a vault path.
    public var openBehavior = ""

    // MARK: Editor

    public var readableLineLength = true
    /// Help: off by default, so a single line break shows as one in reading view.
    public var strictLineBreaks = false
    public var spellcheck = true
    public var autoPairBrackets = true
    public var autoPairMarkdown = true
    public var autoConvertHtml = true
    public var showLineNumber = false
    public var showIndentGuide = true
    /// Help: folding is on by default.
    public var foldHeading = true
    /// Help: folding is on by default.
    public var foldIndent = true
    /// Help: visible by default.
    public var propertiesInDocument = PropertiesInDocument.visible
    /// Help: new tabs open in editing view by default.
    public var defaultViewMode = ViewMode.source
    /// Help: editing view is Live Preview by default, rather than source mode.
    public var livePreview = true
    /// The note's name above its text. Obsidian lists it under Editor › Display.
    public var showInlineTitle = true

    public init() {}

    /// `json` is the contents of `app.json`.
    public init(json: [String: Any]) {
        for field in Self.fields {
            if let value = json[field.key] {
                field.read(&self, value)
            }
        }
    }

    /// Reads the `app.json` of the vault at `root`.
    public init(vault root: URL) {
        self.init(json: VaultConfig.jsonObject(at: Self.file(inVault: root)))
    }

    public static func file(inVault root: URL) -> URL {
        VaultConfig.folder(inVault: root).appending(path: "app.json")
    }

    /// Where a new note goes, from `newFileLocation` and `newFileFolderPath`.
    public var newNoteLocation: NewNoteLocation {
        switch newFileLocation {
        case .root:
            return .vaultFolder
        case .current:
            return .currentFolder
        case .folder:
            let path = newFileFolderPath.split(separator: "/").joined(separator: "/")
            return path.isEmpty ? .vaultFolder : .folder(path)
        }
    }

    /// One `app.json` key and the property it fills. A value of the wrong type leaves the default.
    struct Field {
        let key: String
        let read: (inout AppSettings, Any) -> Void
        /// What to write for the property, or nil to leave the key out.
        let value: (AppSettings) -> JSONValue?

        static func bool(_ key: String, _ property: WritableKeyPath<AppSettings, Bool>) -> Field {
            Field(key: key) { settings, value in
                if let value = value as? Bool { settings[keyPath: property] = value }
            } value: { .bool($0[keyPath: property]) }
        }

        static func optionalBool(_ key: String, _ property: WritableKeyPath<AppSettings, Bool?>) -> Field {
            Field(key: key) { settings, value in
                if let value = value as? Bool { settings[keyPath: property] = value }
            } value: { $0[keyPath: property].map(JSONValue.bool) }
        }

        static func string(_ key: String, _ property: WritableKeyPath<AppSettings, String>) -> Field {
            Field(key: key) { settings, value in
                if let value = value as? String { settings[keyPath: property] = value }
            } value: { .string($0[keyPath: property]) }
        }

        static func choice<Choice: RawRepresentable<String>>(_ key: String, _ property: WritableKeyPath<AppSettings, Choice>) -> Field {
            Field(key: key) { settings, value in
                if let value = (value as? String).flatMap(Choice.init) { settings[keyPath: property] = value }
            } value: { .string($0[keyPath: property].rawValue) }
        }

        static func strings(_ key: String, _ property: WritableKeyPath<AppSettings, [String]>) -> Field {
            Field(key: key) { settings, value in
                if let value = value as? [String] { settings[keyPath: property] = value }
            } value: { .strings($0[keyPath: property]) }
        }
    }

    nonisolated(unsafe) static let fields: [Field] = [
        .choice("newFileLocation", \.newFileLocation),
        .string("newFileFolderPath", \.newFileFolderPath),
        .string("attachmentFolderPath", \.attachmentFolderPath),
        .choice("newLinkFormat", \.newLinkFormat),
        .bool("useMarkdownLinks", \.useMarkdownLinks),
        .optionalBool("alwaysUpdateLinks", \.alwaysUpdateLinks),
        .choice("trashOption", \.trashOption),
        .bool("promptDelete", \.promptDelete),
        .bool("showUnsupportedFiles", \.showUnsupportedFiles),
        .strings("userIgnoreFilters", \.userIgnoreFilters),
        .string("openBehavior", \.openBehavior),
        .bool("readableLineLength", \.readableLineLength),
        .bool("strictLineBreaks", \.strictLineBreaks),
        .bool("spellcheck", \.spellcheck),
        .bool("autoPairBrackets", \.autoPairBrackets),
        .bool("autoPairMarkdown", \.autoPairMarkdown),
        .bool("autoConvertHtml", \.autoConvertHtml),
        .bool("showLineNumber", \.showLineNumber),
        .bool("showIndentGuide", \.showIndentGuide),
        .bool("foldHeading", \.foldHeading),
        .bool("foldIndent", \.foldIndent),
        .choice("propertiesInDocument", \.propertiesInDocument),
        .choice("defaultViewMode", \.defaultViewMode),
        .bool("livePreview", \.livePreview),
        .bool("showInlineTitle", \.showInlineTitle),
    ]
}

/// Obsidian's Excluded files, which search leaves out and suggestions rank last.
public struct ExcludedFiles: Equatable, Sendable {
    /// As written in the setting: a path prefix such as `Arquivo/`, or a regular expression between slashes
    /// such as `/\.excalidraw/`, which matches anywhere in the path. Like Obsidian, both ignore case, spaces
    /// around a filter don't count, and an empty one excludes nothing. A prefix is plain text, so `Arquivo`
    /// also excludes `Arquivo.md` and `Arquivos/`.
    public let filters: [String]
    private let prefixes: [String]
    private let patterns: [Pattern]

    /// `NSRegularExpression` is immutable and safe to share between threads.
    private struct Pattern: @unchecked Sendable {
        let regex: NSRegularExpression
    }

    public init(_ filters: [String]) {
        self.filters = filters
        var prefixes: [String] = []
        var patterns: [Pattern] = []
        for filter in filters.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !filter.isEmpty {
            if filter.count > 2, filter.hasPrefix("/"), filter.hasSuffix("/") {
                // A pattern that doesn't compile excludes nothing.
                let pattern = String(filter.dropFirst().dropLast())
                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                    patterns.append(Pattern(regex: regex))
                }
            } else {
                prefixes.append(filter)
            }
        }
        self.prefixes = prefixes
        self.patterns = patterns
    }

    /// `path` is relative to the vault, like `Arquivo/2020/Nota.md`.
    public func contains(_ path: String) -> Bool {
        // Foundation's comparison also treats composed and decomposed accents as equal.
        if prefixes.contains(where: { path.range(of: $0, options: [.anchored, .caseInsensitive]) != nil }) {
            return true
        }
        guard !patterns.isEmpty else { return false }
        let path = path.precomposedStringWithCanonicalMapping
        let range = NSRange(path.startIndex..., in: path)
        return patterns.contains { $0.regex.firstMatch(in: path, range: range) != nil }
    }

    public static func == (lhs: ExcludedFiles, rhs: ExcludedFiles) -> Bool {
        lhs.filters == rhs.filters
    }
}

/// The Templates core plugin's settings.
public struct TemplateSettings: Equatable, Sendable {
    /// The folder that holds the templates, relative to the vault. Empty when none is set.
    public var folder = ""
    /// For `{{date}}`. Help: `YYYY-MM-DD` by default.
    public var dateFormat = "YYYY-MM-DD"
    /// For `{{time}}`. Help: `HH:mm` by default.
    public var timeFormat = "HH:mm"

    public init() {}

    /// The `dateFormat` and `timeFormat` key names are unconfirmed.
    init(json: [String: Any]) {
        folder = Self.folder(json["folder"])
        dateFormat = Self.format(json["dateFormat"]) ?? dateFormat
        timeFormat = Self.format(json["timeFormat"]) ?? timeFormat
    }

    /// A folder path relative to the vault, without slashes at either end. `/` is the vault folder.
    static func folder(_ value: Any?) -> String {
        (value as? String ?? "")
            .split(separator: "/", omittingEmptySubsequences: true)
            .joined(separator: "/")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Obsidian leaves a format empty to mean its default.
    static func format(_ value: Any?) -> String? {
        guard let format = (value as? String)?.trimmingCharacters(in: .whitespaces), !format.isEmpty else { return nil }
        return format
    }

    static func path(_ value: Any?) -> String {
        (value as? String ?? "").trimmingCharacters(in: .whitespaces)
    }
}

/// The Daily notes core plugin's settings.
public struct DailyNoteSettings: Equatable, Sendable {
    /// Relative to the vault. Empty for the Default location for new notes.
    public var folder = ""
    /// A Moment.js format for the note's name, which may hold folders too. Help: `YYYY-MM-DD` by default.
    public var format = "YYYY-MM-DD"
    /// The template's path relative to the vault, as written in the setting. Empty when none is set.
    public var template = ""
    /// Open today's note when the vault opens, as older versions of Obsidian wrote it. Obsidian 1.15 moves it to
    /// `AppSettings.openBehavior` and takes the key out.
    public var autorun = false

    public init() {}

    init(json: [String: Any]) {
        folder = TemplateSettings.folder(json["folder"])
        format = TemplateSettings.format(json["format"]) ?? format
        template = TemplateSettings.path(json["template"])
        autorun = json["autorun"] as? Bool ?? false
    }
}

/// The Unique note creator core plugin's settings, which Obsidian keeps under its old name, Zettelkasten prefixer.
/// The key names are unconfirmed.
public struct UniqueNoteSettings: Equatable, Sendable {
    /// Relative to the vault. Empty for the Default location for new notes.
    public var folder = ""
    /// A Moment.js format for the note's name. Help: a note made at 09:45 on Jan 1st, 2024 is `202401010945`.
    public var format = "YYYYMMDDHHmm"
    /// The template's path relative to the vault, as written in the setting. Empty when none is set.
    public var template = ""

    public init() {}

    init(json: [String: Any]) {
        folder = TemplateSettings.folder(json["folder"])
        format = TemplateSettings.format(json["format"]) ?? format
        template = TemplateSettings.path(json["template"])
    }
}

/// Which of Obsidian's core plugins are on, from `core-plugins.json`.
public struct CorePlugins: Equatable, Sendable {
    public static let dailyNotes = "daily-notes"
    public static let templates = "templates"
    /// The Unique note creator.
    public static let uniqueNotes = "zk-prefixer"
    public static let pagePreview = "page-preview"
    public static let bases = "bases"
    public static let canvas = "canvas"

    /// What `core-plugins.json` says about each plugin it decides, or nil when the vault has no such file.
    private let written: [String: Bool]?

    public init() {
        written = nil
    }

    /// `json` is the file's contents: an object from plugin id to on or off, or the older array of the ids that
    /// are on.
    init(json: Any?) {
        switch json {
        case let ids as [String]:
            // The array only decides the plugins Obsidian had when it wrote one. Newer ones take their default.
            let listed = Set(ids)
            written = Dictionary(uniqueKeysWithValues: Self.decidedByTheOlderList.map { ($0, listed.contains($0)) })
        case let states as [String: Any]:
            written = states.compactMapValues { $0 as? Bool }
        default:
            written = nil
        }
    }

    public func isEnabled(_ id: String) -> Bool {
        written?[id] ?? Self.enabledByDefault.contains(id)
    }

    /// The plugins Obsidian 1.15 turns on when `core-plugins.json` doesn't decide them. The Unique note creator
    /// and the rest are off.
    static let enabledByDefault: Set<String> = [
        "backlink", "bases", "bookmarks", "canvas", "command-palette", "daily-notes", "editor-status",
        "file-explorer", "file-recovery", "global-search", "graph", "note-composer", "outgoing-link", "outline",
        "page-preview", "properties", "switcher", "sync", "tag-pane", "templates", "word-count",
    ]

    /// The plugins an array in `core-plugins.json` turns on or off, from Obsidian 1.15's list.
    static let decidedByTheOlderList: [String] = [
        "file-explorer", "global-search", "switcher", "graph", "backlink", "outgoing-link", "tag-pane",
        "page-preview", "daily-notes", "templates", "note-composer", "command-palette", "slash-command",
        "editor-status", "starred", "markdown-importer", "zk-prefixer", "random-note", "outline", "word-count",
        "slides", "audio-recorder", "workspaces", "file-recovery", "publish", "sync",
    ]
}
