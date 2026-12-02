import Foundation

/// Obsidian's Default file to open, `openBehavior` in `app.json`: what opens once a vault's last window is back.
public enum OpeningBehavior: Hashable, Sendable {
    /// `""`: the files open last time, and nothing else.
    case lastOpened
    /// `new`: a new note where new notes go.
    case newNote
    /// `daily`: today's daily note.
    case dailyNote
    /// `file:` and a vault path as written, empty until a file is picked.
    case file(String)

    /// Reads the setting. Like Obsidian, a value it doesn't know opens nothing more.
    public init(setting: String) {
        switch setting {
        case "new": self = .newNote
        case "daily": self = .dailyNote
        case _ where setting.hasPrefix("file:"): self = .file(String(setting.dropFirst(5)))
        default: self = .lastOpened
        }
    }

    /// The value `app.json` keeps.
    public var setting: String {
        switch self {
        case .lastOpened: ""
        case .newNote: "new"
        case .dailyNote: "daily"
        case .file(let path): "file:" + path
        }
    }

    /// What to do over the window the vault opened with, as Obsidian's `runOpeningBehavior` decides it.
    /// `openNoteText` is the text of the note that window shows, nil when it shows no note.
    public func action(in tree: [VaultItem], corePlugins: CorePlugins, openNoteText: String?) -> OpeningAction {
        switch self {
        case .lastOpened:
            return .none
        case .newNote:
            // A blank note already on screen does the job, so launching again doesn't pile up untitled notes.
            let showsBlankNote = openNoteText.map {
                Frontmatter.body(of: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } ?? false
            return showsBlankNote ? .none : .createNote
        case .dailyNote:
            return corePlugins.isEnabled(CorePlugins.dailyNotes) ? .openDailyNote : .none
        case .file(let setting):
            return Self.file(named: setting, in: tree).map { .open($0.path) } ?? .none
        }
    }

    /// The file a `file:` setting's path names, matched ignoring case. Nil for a folder or a path the vault lacks.
    public static func file(named setting: String, in tree: [VaultItem]) -> VaultItem? {
        let path = filePath(setting)
        let file = tree.item(atPath: path) ?? tree.allFiles.first {
            LinkResolver.normalized($0.path) == LinkResolver.normalized(path)
        }
        return file?.kind == .folder ? nil : file
    }

    /// The vault path a `file:` setting names, as Obsidian reads it: backslashes as slashes, repeated slashes as
    /// one, none at either end, and `.md` added to a name without an extension.
    static func filePath(_ setting: String) -> String {
        var path = setting
            .replacing(/[\\\/]+/, with: "/")
            .replacing(/^\/+|\/+$/, with: "")
            .replacing(/\u{00A0}|\u{202F}/, with: " ")
        if !path.isEmpty, !hasExtension(path) {
            path += ".md"
        }
        return path.precomposedStringWithCanonicalMapping
    }

    /// Obsidian's test, which reads the whole path: the last dot starts an extension unless it starts or ends the
    /// path, so `Notas/v1.2/Plano` and `Notas/.oculto` get no `.md`.
    private static func hasExtension(_ path: String) -> Bool {
        guard let dot = path.lastIndex(of: ".") else { return false }
        return dot != path.startIndex && path.index(after: dot) != path.endIndex
    }
}

/// What a vault does once its last window is back, as `OpeningBehavior.action` works it out.
public enum OpeningAction: Equatable, Sendable {
    case none
    /// Create an untitled note where new notes go and open it to edit.
    case createNote
    /// Open today's daily note, made from its template when it's missing.
    case openDailyNote
    /// Open the file at this vault path.
    case open(String)
}

extension VaultConfig {
    /// What opens with the vault. An `autorun` that an older Obsidian left in the Daily notes settings counts as
    /// `daily` while `openBehavior` is empty and the plugin is on, as Obsidian 1.15 moves it there when it loads the
    /// plugin. This app only reads it and leaves both files as they are.
    public var openingBehavior: OpeningBehavior {
        if app.openBehavior.isEmpty, dailyNotes.autorun, corePlugins.isEnabled(CorePlugins.dailyNotes) {
            return .dailyNote
        }
        return OpeningBehavior(setting: app.openBehavior)
    }
}

extension DailyNoteSettings {
    /// Takes `autorun` out of the Daily notes settings of the vault at `root`, as Obsidian 1.15 does once Default
    /// file to open holds the choice. The other keys stay as they were, and a vault without the key or the file
    /// is left alone.
    public static func removeAutorun(inVault root: URL) throws {
        let url = VaultConfig.folder(inVault: root).appending(path: "daily-notes.json").resolvingSymlinksInPath()
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            result = Result {
                guard let data = try? Data(contentsOf: url) else { return }
                guard let text = String(data: data, encoding: .utf8) else { throw JSONObjectTextError.notAnObject }
                var object = try JSONObjectText(text)
                try object.remove("autorun")
                if object.text != text {
                    try Data(object.text.utf8).write(to: url, options: .atomic)
                }
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }
}
