import Foundation

/// A link in Obsidian's URI scheme, such as `obsidian://open?vault=Notas&file=Treino`, read into what it asks
/// for. `plan(in:)` turns it into the steps the app takes.
///
/// The app reads two schemes with the same grammar: `obsidian`, which Obsidian.app owns on this Mac, and
/// `obsidian-swift`, which only this app claims.
public struct ObsidianURI: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case open(OpenTarget)
        case new(NoteRequest)
        /// Today's daily note. Takes the same parameters as `new`, except the ones that name the note.
        case daily(NoteRequest)
        /// A note named after the time, by the Unique note creator. Only the content parameters count.
        case unique(NoteRequest)
        case search(query: String?)
        /// Obsidian's vault manager. This app opens its folder picker.
        case chooseVault
        /// For the Hook app: a link to the open note, sent to `x-success` or copied as a Markdown link.
        case hookGetAddress
    }

    public enum OpenTarget: Equatable, Sendable {
        /// Only the vault.
        case vault
        /// A file's name or its path from the vault folder, `.md` optional, possibly followed by `#Heading` or
        /// `#^block`.
        case file(String)
        /// An absolute path on disk, which wins over `vault` and `file`.
        case path(String)
    }

    /// Which note `new` writes.
    public enum NoteTarget: Equatable, Sendable {
        /// No name given: `Untitled` where new notes go.
        case untitled
        /// `name`: a note name placed by the vault's Default location for new notes.
        case name(String)
        /// `file`: a path from the vault folder, including the name. Wins over `name`.
        case file(String)
        /// `path`: an absolute path on disk. Wins over `file`.
        case path(String)
    }

    /// What happens to a note that already exists.
    public enum Placement: Equatable, Sendable {
        /// Make the note. `new` picks a free name when the one asked for is taken.
        case create
        /// `append`: add the content at the end, merging its properties into the note's.
        case append
        /// `prepend`: add the content at the start, after the properties, merging those.
        case prepend
        /// `overwrite`: replace the note. Only counts without `append` or `prepend`.
        case overwrite
    }

    /// How appended or prepended content is set apart from what's there.
    public enum Spacing: String, Equatable, Sendable {
        /// A blank line between them. The default.
        case auto
        /// The content starts on a new line.
        case newline
        /// No line break.
        case inline
    }

    /// The parameters of `new`, `daily` and `unique`.
    public struct NoteRequest: Equatable, Sendable {
        public var target: NoteTarget = .untitled
        public var content: String?
        /// `clipboard`: the clipboard's text takes the place of `content`.
        public var usesClipboard = false
        /// `silent`: the note isn't opened.
        public var isSilent = false
        public var placement: Placement = .create
        /// `heading`: the content goes in the section under this heading rather than the whole note.
        public var heading: String?
        /// Nil when the link doesn't give one, which works as `auto`.
        public var spacing: Spacing?

        public init() {}
    }

    public enum ParseError: Error, Equatable, LocalizedError {
        case notAURI
        case unknownScheme(String)
        case unknownAction(String)

        public var errorDescription: String? {
            switch self {
            case .notAURI: "The link isn't an Obsidian URI."
            case .unknownScheme(let scheme): "Obsidian Swift doesn't open “\(scheme):” links."
            case .unknownAction(let action): "Obsidian Swift doesn't know the “\(action)” action."
            }
        }
    }

    /// `obsidian` or `obsidian-swift`, in lowercase.
    public var scheme: String
    public var action: Action
    /// The vault's name, as `vault` or the shorthand gives it. Nil means the open vault.
    public var vault: String?
    /// `x-success` and `x-error`, as written. They're only followed when the user allows URI callbacks.
    public var successCallback: String?
    public var errorCallback: String?

    public static let obsidianScheme = "obsidian"
    /// The scheme only this app claims, for testing the handler while Obsidian.app keeps `obsidian://`.
    public static let appScheme = "obsidian-swift"
    public static let schemes: Set<String> = [obsidianScheme, appScheme]

    public init(action: Action, vault: String? = nil, scheme: String = obsidianScheme) {
        self.scheme = scheme
        self.action = action
        self.vault = vault
    }

    /// Reads a link as text rather than a `URL`, because the documented shorthands hold raw spaces, as in
    /// `obsidian://vault/my vault/my note`.
    public init(parsing text: String) throws(ParseError) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = text.firstIndex(of: ":") else { throw .notAURI }
        let scheme = text[..<colon].lowercased()
        guard Self.schemes.contains(scheme) else { throw .unknownScheme(scheme) }
        var rest = text[text.index(after: colon)...]
        guard rest.hasPrefix("//") else { throw .notAURI }
        rest = rest.dropFirst(2)

        // An unencoded `#` stays in its parameter, so `file=Note#Heading` keeps its heading.
        let (rawAction, rawQuery) = rest.splitOnce("?")
        let parameters = Self.parameters(in: rawQuery ?? "")
        self.scheme = scheme
        vault = parameters["vault"]
        successCallback = parameters["x-success"]
        errorCallback = parameters["x-error"]

        if rawAction.hasPrefix("/") {
            // `obsidian:///absolute/path/to/note`.
            action = .open(.path(Self.decoded(rawAction)))
            return
        }
        if rawAction.hasPrefix("vault/") {
            // `obsidian://vault/my vault/my note`. Each part decodes on its own, so `%2F` in a name stays in it.
            let parts = rawAction.dropFirst("vault/".count).split(separator: "/", omittingEmptySubsequences: false)
            vault = parts.first.map(Self.decoded).flatMap { $0.isEmpty ? nil : $0 }
            let file = parts.dropFirst().map(Self.decoded).joined(separator: "/")
            action = .open(file.isEmpty ? .vault : .file(file))
            return
        }

        let name = Self.decoded(rawAction).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch name {
        case "open":
            if let path = parameters["path"] {
                action = .open(.path(path))
            } else if let file = parameters["file"] {
                action = .open(.file(file))
            } else {
                action = .open(.vault)
            }
        case "new":
            action = .new(Self.noteRequest(parameters))
        case "daily":
            action = .daily(Self.noteRequest(parameters))
        case "unique":
            action = .unique(Self.noteRequest(parameters))
        case "search":
            action = .search(query: parameters["query"])
        case "choose-vault":
            action = .chooseVault
        case "hook-get-address":
            action = .hookGetAddress
        default:
            throw .unknownAction(name)
        }
    }

    private static func noteRequest(_ parameters: [String: String]) -> NoteRequest {
        var request = NoteRequest()
        if let path = parameters["path"] {
            request.target = .path(path)
        } else if let file = parameters["file"] {
            request.target = .file(file)
        } else if let name = parameters["name"] {
            request.target = .name(name)
        }
        request.content = parameters["content"]
        request.usesClipboard = isOn(parameters["clipboard"])
        request.isSilent = isOn(parameters["silent"])
        request.heading = parameters["heading"].flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        // Like Obsidian, a value it doesn't know counts as `auto`.
        request.spacing = parameters["spacing"].flatMap { $0.isEmpty ? nil : Spacing(rawValue: $0.lowercased()) ?? .auto }
        // Obsidian prepends whenever the link says prepend, even with append.
        if isOn(parameters["prepend"]) {
            request.placement = .prepend
        } else if isOn(parameters["append"]) {
            request.placement = .append
        } else if request.heading != nil {
            // Obsidian 1.15.1: "obsidian://new with a heading but no append or prepend now appends to that heading".
            request.placement = .append
        } else if isOn(parameters["overwrite"]) {
            request.placement = .overwrite
        }
        return request
    }

    /// A flag counts when it's there, as `silent` or `append=true`. Only an explicit `false` turns it off.
    private static func isOn(_ value: String?) -> Bool {
        guard let value else { return false }
        return value.lowercased() != "false"
    }

    /// `a=1&b=2`, percent-decoded like JavaScript's `decodeURIComponent`, so `+` stays a plus. A parameter
    /// given twice keeps its last value, and one without `=` is an empty string.
    private static func parameters(in query: Substring) -> [String: String] {
        var parameters: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let (key, value) = pair.splitOnce("=")
            parameters[decoded(key)] = value.map(decoded) ?? ""
        }
        return parameters
    }

    /// A malformed escape such as `100%` leaves the text as written.
    private static func decoded(_ text: Substring) -> String {
        String(text).removingPercentEncoding ?? String(text)
    }
}

// MARK: Writing links

extension ObsidianURI {
    /// The link Obsidian's Copy Obsidian URL writes for a file: `obsidian://open?vault=Notas&file=Pasta%2FNota`.
    /// A note's path leaves out `.md`, and other files keep their extension.
    public static func openURL(vault: String, path: String, scheme: String = obsidianScheme) -> String {
        let file = path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
        return "\(scheme)://open?vault=\(encoded(vault))&file=\(encoded(file))"
    }

    /// `[Nota](obsidian://open?…)`, what `hook-get-address` copies without `x-success`.
    public static func markdownLink(name: String, url: String) -> String {
        let name = name.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(name)](\(url))"
    }

    public enum AddressReply: Equatable, Sendable {
        case nothing
        /// `x-success` gets the open file, as for any link that worked.
        case success
        /// The clipboard gets this Markdown link.
        case copy(String)
        /// This `x-error` URL opens.
        case error(URL)
    }

    /// What `hook-get-address` does, as Obsidian 1.15.1 does it: nothing unless the user allows URI callbacks.
    /// With a file open, `x-success` gets it, or the clipboard gets a Markdown link to it without one. With none
    /// open, `x-error` hears `NotFound`.
    public func addressReply(vault: String, openFile: (name: String, path: String)?, allowsCallbacks: Bool) -> AddressReply {
        guard allowsCallbacks else { return .nothing }
        guard let openFile else {
            let url = errorCallback.flatMap {
                Self.callbackURL($0, adding: ["errorCode": "NotFound", "errorMessage": "No file is open at the moment"])
            }
            return url.map(AddressReply.error) ?? .nothing
        }
        if successCallback != nil { return .success }
        return .copy(Self.markdownLink(name: openFile.name, url: Self.openURL(vault: vault, path: openFile.path)))
    }

    /// `callback` with `parameters` added to its query, encoded like `encodeURIComponent`. Nil when `callback`
    /// isn't a URL with a scheme, or is one a callback mustn't open: a `file:` URL would launch whatever it
    /// points to, and an Obsidian link would come straight back.
    public static func callbackURL(_ callback: String, adding parameters: KeyValuePairs<String, String>) -> URL? {
        guard let base = URL(string: callback), let scheme = base.scheme?.lowercased(),
              scheme != "file", !schemes.contains(scheme) else { return nil }
        let query = parameters.map { "\(encoded($0.key))=\(encoded($0.value))" }.joined(separator: "&")
        guard !query.isEmpty else { return base }
        let separator = callback.contains("?") ? (callback.hasSuffix("?") || callback.hasSuffix("&") ? "" : "&") : "?"
        return URL(string: callback + separator + query)
    }

    /// Encodes all but the characters JavaScript's `encodeURIComponent` leaves alone, so `/`, `+`, `&` and `#`
    /// are escaped too.
    public static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: componentCharacters) ?? text
    }

    private static let componentCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()"
    )
}

// MARK: Who handles a link

extension ObsidianURI {
    public enum Route: Equatable, Sendable {
        /// The app runs the link.
        case handle
        /// The link goes to Obsidian.app unchanged.
        case forward
    }

    /// Where a link that reaches the app from outside goes. `obsidian://` belongs to Obsidian.app until the user
    /// makes this app the default for it, so until then a link that arrives anyway, as when Launch Services picks
    /// this app, goes on to Obsidian.app. Links clicked inside a note never ask: the app runs them.
    public static func route(
        scheme: String, isDefaultForObsidianLinks: Bool, isObsidianInstalled: Bool
    ) -> Route {
        guard scheme.lowercased() == obsidianScheme, !isDefaultForObsidianLinks, isObsidianInstalled else { return .handle }
        return .forward
    }

    /// Whether the user's choice to open `obsidian://` links in this app still holds, given the bundle identifier
    /// of the app Launch Services sends them to. Obsidian.app makes itself their handler again each time it
    /// starts, and then the choice has lapsed. Launch Services naming this app isn't a choice on its own, since it
    /// can pick a release build by itself.
    public static func choiceHolds(optedIn: Bool, handler: String?, thisApp: String?) -> Bool {
        guard optedIn, let handler, let thisApp else { return false }
        return handler.lowercased() == thisApp.lowercased()
    }
}
