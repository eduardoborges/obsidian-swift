import Foundation

/// What the app does for an `obsidian://` link, worked out without touching the vault or the screen.
public enum URIPlan: Equatable, Sendable {
    /// The link names only the vault, which is open already.
    case showVault
    case open(path: String, subpath: LinkSubpath?)
    /// Create or change a note, then open it unless the link is `silent`.
    case write(NoteWrite, opens: Bool)
    /// Search the vault for the text, or just show the search field for an empty one.
    case search(String)
    case chooseVault
    /// `hook-get-address`: a link to the open note.
    case copyAddress
}

/// A note to write.
public struct NoteWrite: Equatable, Sendable {
    public let path: String
    /// The note's text when the plan read it, or nil for a note that doesn't exist yet. The app writes only if
    /// the note still holds it.
    public let original: String?
    public let text: String

    public init(path: String, original: String?, text: String) {
        self.path = path
        self.original = original
        self.text = text
    }
}

/// Why a link can't be followed, as the alert and `x-error` say it.
public enum URIProblem: Error, Equatable, LocalizedError {
    case noVault
    case vaultNotOpen(String)
    /// A 16-character vault ID. Obsidian keeps the IDs in its own support folder, which the sandbox can't read.
    case vaultID(String)
    case fileNotFound(String)
    case outsideVault(String)
    /// `new` names a file that isn't a note, as `Mapa.canvas`.
    case notANote(String)
    case invalidName(NewNoteNameError)
    /// The core plugin's name, as Obsidian's settings show it.
    case pluginOff(String)
    case unreadable(String)
    /// `new` gives `spacing` without `append`, `prepend` or `heading`, which Obsidian refuses.
    case spacingWithoutPlacement
    /// The Daily notes or Unique note creator settings name a template the vault doesn't have.
    case templateNotFound(String)
    /// No time near now gives the Unique note creator's format a name that's free, as for a format without the
    /// time. The format.
    case noUniqueName(String)
    /// `heading` names a heading the note doesn't have. The heading, then the note's path.
    case headingNotFound(String, path: String)

    public var errorDescription: String? {
        switch self {
        case .noVault:
            "Open a vault first."
        case .vaultNotOpen(let name):
            "The vault “\(name)” isn't open in Obsidian Swift."
        case .vaultID(let id):
            "Obsidian Swift can't find a vault by its ID (\(id)). Use the vault's name in the link instead."
        case .fileNotFound(let name):
            "There's no file named “\(name)” in the vault."
        case .outsideVault(let path):
            "“\(path)” isn't in the open vault."
        case .notANote(let name):
            "“\(name)” isn't a note, so a link can't create it."
        case .invalidName(let problem):
            problem.localizedDescription
        case .pluginOff(let plugin):
            "\(plugin) is turned off in this vault's core plugins."
        case .unreadable(let path):
            "Couldn't read “\(path)”."
        case .spacingWithoutPlacement:
            "The link gives spacing without append, prepend or heading, so nothing was done."
        case .templateNotFound(let template):
            "The template “\(template)” isn't in the vault, so no note was made. Check the template in Obsidian's settings."
        case .noUniqueName(let format):
            "The Unique note creator's format, “\(format)”, gives no name that's free. Add the time to it in Obsidian's settings."
        case .headingNotFound(let heading, let path):
            "“\(path)” has no heading “\(heading)”, so nothing was added to it."
        }
    }
}

/// What a plan reads about the vault and the app.
public struct URIContext {
    /// The open vault's folder, nil when none is open.
    public var vault: URL?
    public var tree: [VaultItem]
    public var resolver: LinkResolver
    public var config: VaultConfig
    /// The open file, for `newFileLocation` set to the current folder.
    public var currentFile: String?
    public var now: Date
    public var timeZone: TimeZone
    public var locale: Locale
    /// The text of the note at a vault path: the editor's when it's open there, otherwise the file's.
    public var readNote: (String) -> String?
    /// Only called for a link with `clipboard`, since reading text another app copied can ask the user first.
    public var clipboard: () -> String?

    public init(
        vault: URL?, tree: [VaultItem], config: VaultConfig, currentFile: String? = nil, now: Date = Date(),
        timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent,
        readNote: @escaping (String) -> String?, clipboard: @escaping () -> String? = { nil }
    ) {
        self.vault = vault
        self.tree = tree
        resolver = LinkResolver(tree: tree)
        self.config = config
        self.currentFile = currentFile
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.readNote = readNote
        self.clipboard = clipboard
    }
}

extension ObsidianURI {
    /// The steps the link asks for in the vault `context` describes.
    public func plan(in context: URIContext) throws(URIProblem) -> URIPlan {
        switch action {
        case .chooseVault:
            return .chooseVault
        case .open(.path(let path)):
            // `path` wins over `vault`, so only the open vault's folder matters.
            guard context.vault != nil else { throw .noVault }
            return try open(at: path, in: context)
        case .open(.vault):
            try checkVault(context)
            return .showVault
        case .open(.file(let file)):
            try checkVault(context)
            return try open(file, in: context)
        case .new(let request):
            if case .path = request.target {
                guard context.vault != nil else { throw .noVault }
            } else {
                try checkVault(context)
            }
            return try planNew(request, in: context)
        case .daily(let request):
            try checkVault(context)
            return try planDaily(request, in: context)
        case .unique(let request):
            try checkVault(context)
            return try planUnique(request, in: context)
        case .search(let query):
            try checkVault(context)
            return .search(query ?? "")
        case .hookGetAddress:
            try checkVault(context)
            return .copyAddress
        }
    }

    private func checkVault(_ context: URIContext) throws(URIProblem) {
        guard let root = context.vault else { throw .noVault }
        // Obsidian finds the vault by a name in any case.
        guard let name = vault, name.compare(root.lastPathComponent, options: .caseInsensitive) != .orderedSame else { return }
        let isID = name.count == 16 && name.allSatisfy(\.isHexDigit)
        throw isID ? .vaultID(name) : .vaultNotOpen(name)
    }

    // MARK: open

    /// `file` is a name or vault path, `.md` optional, with an optional `#Heading` or `#^block`.
    private func open(_ file: String, in context: URIContext) throws(URIProblem) -> URIPlan {
        let (target, heading) = file[...].splitOnce("#")
        let name = target.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !name.isEmpty, let item = context.resolver.resolve(WikiLink(target: name)) else {
            throw .fileNotFound(name)
        }
        return .open(path: item.path, subpath: heading.flatMap(LinkSubpath.init))
    }

    private func open(at absolutePath: String, in context: URIContext) throws(URIProblem) -> URIPlan {
        let path = try vaultPath(of: absolutePath, in: context)
        guard let item = context.resolver.file(atPath: path) ?? context.resolver.file(atPath: path + ".md") else {
            throw .fileNotFound(path)
        }
        return .open(path: item.path, subpath: nil)
    }

    private func vaultPath(of absolutePath: String, in context: URIContext) throws(URIProblem) -> String {
        guard let root = context.vault,
              let path = FileOperations.vaultPath(of: URL(filePath: absolutePath), inVault: root) else {
            throw .outsideVault(absolutePath)
        }
        return path
    }

    // MARK: new

    private func planNew(_ request: NoteRequest, in context: URIContext) throws(URIProblem) -> URIPlan {
        if request.spacing != nil, request.placement != .append, request.placement != .prepend {
            throw .spacingWithoutPlacement
        }
        let path: String
        switch request.target {
        case .untitled:
            let folder = newNoteFolder(context)
            path = folder.isEmpty ? "Untitled.md" : "\(folder)/Untitled.md"
        case .name(let name):
            path = try Self.noteName(name).path(in: newNoteFolder(context))
        case .file(let file):
            path = try Self.noteName(file).components.joined(separator: "/") + ".md"
        case .path(let absolutePath):
            path = try Self.noteName(try vaultPath(of: absolutePath, in: context)).components.joined(separator: "/") + ".md"
        }
        let content = content(of: request, in: context)

        if request.placement != .create, let existing = try existingNote(request.target, in: context) {
            return try change(existing, with: content, request, in: context)
        }
        // Like Obsidian, a name that's taken gets the next free one, so the note that's there never changes.
        let free = CoreNotes.freePath(for: context.tree.spelledOnDisk(path)) { context.resolver.file(atPath: $0) != nil }
        let text = request.heading == nil ? content : NoteInsertion.inserting(
            content, into: "", at: .end, heading: request.heading, spacing: request.spacing ?? .auto
        )
        return .write(NoteWrite(path: free, original: nil, text: text), opens: !request.isSilent)
    }

    /// The note a link that changes one names, found as Obsidian 1.15.1 finds it: `name` and `file` as a link
    /// would, so `name=Inbox` finds `Inbox.md` in any folder, then `file` as a vault path in any case.
    private func existingNote(_ target: NoteTarget, in context: URIContext) throws(URIProblem) -> VaultItem? {
        switch target {
        case .untitled:
            return nil
        case .name(let name):
            return context.resolver.resolve(WikiLink(target: name))
        case .file(let file):
            return context.resolver.resolve(WikiLink(target: file)) ?? context.resolver.file(atPath: file)
        case .path(let absolutePath):
            let path = try vaultPath(of: absolutePath, in: context)
            return context.resolver.file(atPath: path) ?? context.resolver.file(atPath: path + ".md")
        }
    }

    /// Where `name` and an untitled note go: the vault's Default location for new notes.
    private func newNoteFolder(_ context: URIContext) -> String {
        context.config.app.newNoteLocation.folder(currentFile: context.currentFile, in: context.tree)
    }

    // MARK: daily and unique

    private func planDaily(_ request: NoteRequest, in context: URIContext) throws(URIProblem) -> URIPlan {
        guard context.config.corePlugins.isEnabled(CorePlugins.dailyNotes) else { throw .pluginOff("Daily notes") }
        let settings = context.config.dailyNotes
        let name = CoreNotes.dailyNoteName(for: context.now, settings: settings, timeZone: context.timeZone, locale: context.locale)
        let folder = CoreNotes.folder(settings.folder, config: context.config, tree: context.tree)
        let path = context.tree.spelledOnDisk(CoreNotes.path(name, in: folder))
        _ = try Self.noteName(path)
        let content = content(of: request, in: context)
        // Obsidian's daily handler ignores `overwrite`: the content goes at the start with `prepend`, and at the
        // end otherwise.
        var request = request
        request.placement = request.placement == .prepend ? .prepend : .append

        if let existing = context.resolver.file(atPath: path) {
            return try change(existing, with: content, request, in: context)
        }
        // Obsidian fills in a daily or unique note's template with the default formats, whatever the Templates
        // settings say.
        let variables = TemplateVariables(title: name, date: context.now, timeZone: context.timeZone, locale: context.locale)
        let text = try Self.newNote(from: settings.template, variables: variables, adding: content, request, in: context)
        return .write(NoteWrite(path: path, original: nil, text: text), opens: !request.isSilent)
    }

    private func planUnique(_ request: NoteRequest, in context: URIContext) throws(URIProblem) -> URIPlan {
        guard context.config.corePlugins.isEnabled(CorePlugins.uniqueNotes) else { throw .pluginOff("Unique note creator") }
        let settings = context.config.uniqueNotes
        // Like Obsidian, a name is taken while the name of any file in the vault starts with it.
        let files = context.tree.allFiles.map(\.url.lastPathComponent)
        guard let name = CoreNotes.uniqueNoteName(
            for: context.now, settings: settings, timeZone: context.timeZone, locale: context.locale,
            isTaken: { name in files.contains { $0.hasPrefix(name) } }
        ) else { throw .noUniqueName(settings.format) }
        let folder = CoreNotes.folder(settings.folder, config: context.config, tree: context.tree)
        let wanted = context.tree.spelledOnDisk(CoreNotes.path(name, in: folder))
        _ = try Self.noteName(wanted)
        // A format with a folder in it, like `YYYY/YYYYMMDDHHmm`, never matches a file's name above. Obsidian then
        // numbers the path when it's taken, as for any new file.
        let path = CoreNotes.freePath(for: wanted) { context.resolver.file(atPath: $0) != nil }
        let variables = TemplateVariables(title: name, date: context.now, timeZone: context.timeZone, locale: context.locale)
        // Obsidian's unique handler only appends, with the default spacing.
        var added = request
        added.placement = .append
        added.heading = nil
        added.spacing = nil
        let text = try Self.newNote(from: settings.template, variables: variables, adding: content(of: request, in: context), added, in: context)
        return .write(NoteWrite(path: path, original: nil, text: text), opens: !request.isSilent)
    }

    /// A new note's text: the template with its variables filled in, when the setting names one, and the link's
    /// content added as `append` or `prepend` would. Like Obsidian, a template that isn't there stops the note
    /// from being made.
    private static func newNote(
        from template: String, variables: TemplateVariables, adding content: String, _ request: NoteRequest, in context: URIContext
    ) throws(URIProblem) -> String {
        var base = ""
        if !template.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let file = Templates.file(named: template, resolver: context.resolver) else { throw .templateNotFound(template) }
            guard let text = context.readNote(file.path) else { throw .unreadable(file.path) }
            base = variables.expand(text)
        }
        guard !content.isEmpty || request.heading != nil else { return base }
        return NoteInsertion.inserting(
            content, into: base, at: request.placement == .prepend ? .start : .end,
            heading: request.heading, spacing: request.spacing ?? .auto
        )
    }

    // MARK: Changing a note

    private func change(_ note: VaultItem, with content: String, _ request: NoteRequest, in context: URIContext) throws(URIProblem) -> URIPlan {
        guard note.kind == .note else { throw .notANote(note.path) }
        // Like Obsidian, a link with nothing to add or write only opens the note.
        guard !content.isEmpty else { return .open(path: note.path, subpath: nil) }
        guard let original = context.readNote(note.path) else { throw .unreadable(note.path) }
        let text: String
        switch request.placement {
        case .overwrite:
            text = content
        case .append, .prepend:
            // Obsidian's help doesn't say what a missing heading does, so a note that exists stays as it is.
            if let heading = request.heading, AnchorLocator.section(under: [heading], in: original) == nil {
                throw .headingNotFound(heading, path: note.path)
            }
            text = NoteInsertion.inserting(
                content, into: original, at: request.placement == .prepend ? .start : .end,
                heading: request.heading, spacing: request.spacing ?? .auto
            )
        case .create:
            text = original
        }
        return .write(NoteWrite(path: note.path, original: original, text: text), opens: !request.isSilent)
    }

    private func content(of request: NoteRequest, in context: URIContext) -> String {
        request.usesClipboard ? context.clipboard() ?? "" : request.content ?? ""
    }

    // MARK: Names

    /// A note name or vault path as a link gives it. Refuses other kinds of file, and names Obsidian on macOS
    /// can't store, `..` among them.
    private static func noteName(_ text: String) throws(URIProblem) -> NewNoteName {
        let text = String(text.drop { $0 == "/" })
        if MissingNote.fileExtension(of: text) != nil {
            throw .notANote(text)
        }
        do {
            return try NewNoteName(text, forbidding: NewNoteName.reservedCharactersOnMac)
        } catch {
            throw .invalidName(error)
        }
    }
}
