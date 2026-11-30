import Foundation

/// Writes a new link to a file the way the vault's Files and links settings ask: a wikilink or a Markdown link
/// (`useMarkdownLinks`), with the file's name when no other file has it, the path from the linking note or the
/// vault path (`newLinkFormat`). Every link it writes resolves back to the same file from the note it's written in.
/// A wikilink can't hold `#`, `|`, `[` or `]` in its target, so a file whose name has one gets a Markdown link.
public struct LinkFormatter: Sendable {
    public let resolver: LinkResolver
    public let format: AppSettings.LinkFormat
    public let usesMarkdownLinks: Bool

    public init(resolver: LinkResolver, format: AppSettings.LinkFormat = .shortest, usesMarkdownLinks: Bool = false) {
        self.resolver = resolver
        self.format = format
        self.usesMarkdownLinks = usesMarkdownLinks
    }

    public init(resolver: LinkResolver, settings: AppSettings) {
        self.init(resolver: resolver, format: settings.newLinkFormat, usesMarkdownLinks: settings.useMarkdownLinks)
    }

    /// A link from the note at `sourcePath` to `file`: `[[Treino#Semana atual|treino]]`, or
    /// `[treino](Treino.md#Semana%20atual)` with Markdown links. A link to a heading or block of the note itself
    /// leaves the note out, as in `[[#Semana atual]]`.
    /// - Parameters:
    ///   - subpath: What follows `#`, as `WikiLink.heading` holds it: `Plan`, `Plan#Week 1` or `^summary`.
    ///   - alias: The text the link shows. A wikilink drops one that only repeats the link in another case. A
    ///     Markdown link shows the file's name without one, and a Markdown embed shows nothing.
    ///   - isEmbed: Starts the link with `!`.
    ///   - inTable: Escapes the pipes in the link, so a table doesn't split its cell there.
    public func link(
        to file: VaultItem,
        from sourcePath: String,
        subpath: String? = nil,
        alias: String? = nil,
        isEmbed: Bool = false,
        inTable: Bool = false
    ) -> String {
        let bang = isEmbed ? "!" : ""
        let subpath = subpath.flatMap { $0.isEmpty ? nil : $0 }
        let isOwnNote = subpath != nil && LinkResolver.normalized(file.path) == LinkResolver.normalized(sourcePath)
        let target = isOwnNote ? "" : target(for: file, from: sourcePath)

        if !usesMarkdownLinks, !target.contains(where: Self.wikilinkReserved.contains) {
            var text = target + (subpath.map { "#" + $0 } ?? "")
            var alias = alias
            if let shown = alias, shown.lowercased() == text.lowercased() {
                text = shown
                alias = nil
            }
            return bang + "[[" + text + (alias.map { (inTable ? "\\|" : "|") + $0 } ?? "") + "]]"
        }

        let path = target.isEmpty || file.kind != .note ? target : target + ".md"
        let fragment = subpath.map { "#" + $0.split(separator: "#", omittingEmptySubsequences: false).map(Self.encoded).joined(separator: "#") } ?? ""
        let text = alias ?? (isEmbed ? "" : file.name)
        return bang + "[" + Self.escapedLinkText(text, inTable: inTable) + "](" + Self.encoded(path) + fragment + ")"
    }

    private static let wikilinkReserved: Set<Character> = ["#", "|", "[", "]"]

    /// The target alone, without `.md` for a note: `Treino`, `../Saúde/Treino` or `Áreas/Saúde/Treino`.
    public func target(for file: VaultItem, from sourcePath: String) -> String {
        switch format {
        case .shortest:
            return resolver.linkTarget(for: file)
        case .absolute:
            return LinkResolver.linkPath(of: file)
        case .relative:
            let path = relativePath(to: file, from: sourcePath)
            // From the vault folder the relative path is the vault path, and a name no other file has needs no
            // folder. Anything else inside the note's folder could match another file first, like one at the same
            // path from the vault folder, so `./` keeps it relative.
            let isVaultPath = !sourcePath.contains("/")
            if path.hasPrefix("../") || isVaultPath || path == resolver.linkTarget(for: file) {
                return path
            }
            return "./" + path
        }
    }

    /// `../` for each of the source's folders that the file isn't in, then the rest of the file's path.
    private func relativePath(to file: VaultItem, from sourcePath: String) -> String {
        let sourceFolders = sourcePath.split(separator: "/").dropLast()
        let target = LinkResolver.linkPath(of: file).split(separator: "/")
        let shared = zip(sourceFolders, target.dropLast())
            .prefix { LinkResolver.normalized(String($0)) == LinkResolver.normalized(String($1)) }
            .count
        let up = Array(repeating: "..", count: sourceFolders.count - shared)
        return (up + target.dropFirst(shared).map(String.init)).joined(separator: "/")
    }

    /// Percent-encodes spaces and the ASCII characters a Markdown link destination can't hold as they are. Like
    /// Obsidian, it leaves accents and emoji as written: `Saúde/Roteiro do app.md` becomes
    /// `Saúde/Roteiro%20do%20app.md`. Folders keep their slashes.
    static func encoded(_ path: some StringProtocol) -> String {
        // `addingPercentEncoding` encodes all non-ASCII text whatever the allowed set says, so it only gets the
        // characters that need encoding.
        path.unicodeScalars.map { scalar in
            keepsAsWritten(scalar) ? String(scalar) : String(scalar).addingPercentEncoding(withAllowedCharacters: []) ?? ""
        }.joined()
    }

    /// Unreserved URL characters and a few safe ones. `:` is left out so a name can't read as a URL scheme,
    /// and parentheses so an unbalanced one can't end the link. Beyond ASCII, only spaces and control
    /// characters need encoding.
    private static func keepsAsWritten(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.isASCII else {
            return !scalar.properties.isWhitespace && scalar.properties.generalCategory != .control
        }
        return safeASCII.contains(scalar)
    }

    private static let safeASCII = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/!$&'*+,;=@^".unicodeScalars)

    /// A backslash first, so the ones added for brackets stay single. In a table, a pipe would end the cell.
    private static func escapedLinkText(_ text: String, inTable: Bool) -> String {
        var escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        if inTable {
            escaped = escaped.replacingOccurrences(of: "|", with: "\\|")
        }
        return escaped
    }
}
