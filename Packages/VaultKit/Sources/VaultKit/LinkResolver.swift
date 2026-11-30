import Foundation

/// Finds the file a link points to, the way Obsidian's `getLinkpathDest` does in version 1.15.
///
/// From the note that holds it, a link resolves in this order:
/// 1. An empty target, as in `[[#Heading]]`, is the note itself.
/// 2. Only files with the link's name count: `[[Saúde/Treino]]` looks at the files named `Treino.md`. When the
///    target is a bare name and one file has it, that file wins.
/// 3. A target that starts with `./` or `../` is first tried as a path from the note's folder. `../` stops at
///    the vault folder.
/// 4. Then a vault path, with or without a leading slash. A target that starts with a slash stops here.
/// 5. Then any file whose path ends with the target, even partway through a folder name. Files whose path
///    starts with the note's folder come first, again without checking for a whole folder name, then the
///    shortest path in UTF-16 units. So a link in `💼 Trabalho/🎫 Tickets` to a daily note that both
///    `💼 Trabalho/📓 Diario` and `🏠 Pessoal/📓 Diario` have goes to `🏠 Pessoal`, the shorter path.
///    Obsidian breaks a tie by the order it loaded the files, which this can't know, so the first path in
///    alphabetical order wins instead.
///
/// Matching ignores case and Unicode normalization.
public struct LinkResolver: Sendable {
    private struct Entry: Sendable {
        let file: VaultItem
        /// The path as links write it: notes without `.md`, attachments with their extension.
        let linkPath: String
        let fullPath: String
        /// Obsidian compares JavaScript string lengths, which count UTF-16 units: most emoji count two.
        let length: Int

        init(_ file: VaultItem) {
            let path = file.path.precomposedStringWithCanonicalMapping
            self.file = file
            fullPath = path.lowercased()
            linkPath = file.kind == .note ? String(fullPath.dropLast(3)) : fullPath
            length = path.utf16.count
        }

        /// The tie-break between files that match a link equally well: the shortest path, then alphabetical.
        /// Both paths are NFC already, so comparing their bytes is enough, and faster than `<` on `String`.
        static func comesFirst(_ lhs: Entry, _ rhs: Entry) -> Bool {
            lhs.length != rhs.length ? lhs.length < rhs.length : lhs.fullPath.utf8.lexicographicallyPrecedes(rhs.fullPath.utf8)
        }
    }

    /// Keyed by the file name in `linkPath` and in `fullPath`, since a link that matches a file ends with
    /// one of them. Backlinks resolve every link in the vault, and checking every file for each link would
    /// take about 60 ms on an 800-file vault. Each list is in `Entry.comesFirst` order.
    private let entriesByName: [String: [Entry]]
    /// Keyed by `fullPath`, and by `linkPath` for notes.
    private let entriesByPath: [String: Entry]

    public init(tree: [VaultItem]) {
        let entries = tree.allFiles.map(Entry.init).sorted(by: Entry.comesFirst)
        var entriesByName: [String: [Entry]] = [:]
        for entry in entries {
            for name in Set([Self.fileName(in: entry.linkPath), Self.fileName(in: entry.fullPath)]) {
                entriesByName[name, default: []].append(entry)
            }
        }
        self.entriesByName = entriesByName

        // A note's link path goes in first, so `[[Note]]` finds `Note.md` before a file named just `Note`.
        var entriesByPath: [String: Entry] = [:]
        for entry in entries where entry.file.kind == .note {
            entriesByPath[entry.linkPath] = entriesByPath[entry.linkPath] ?? entry
        }
        for entry in entries {
            entriesByPath[entry.fullPath] = entriesByPath[entry.fullPath] ?? entry
        }
        self.entriesByPath = entriesByPath
    }

    /// Whether `[[Treino]]`, `[[Saúde/Treino]]` or `[[grafico-cargas.png]]` points to any file, without knowing
    /// which note holds it. It resolves as if from a note in the vault folder, so with several matches the
    /// shortest path wins. An empty target matches nothing.
    public func resolve(_ link: WikiLink) -> VaultItem? {
        resolve(target: link.target, from: nil)
    }

    /// The file a link in the note at `sourcePath` points to.
    public func resolve(_ link: WikiLink, from sourcePath: String) -> VaultItem? {
        resolve(target: link.target, from: sourcePath)
    }

    /// A Markdown link such as `Projetos/Roteiro%20do%20app.md#Fase%201`, from the note at `notePath`. The path
    /// resolves like a wikilink's target, so `Nota` finds `Nota.md`. When nothing matches the whole path, as
    /// after its folder moved, the link falls back to the file's name. Web links resolve to nothing.
    public func resolve(markdownPath destination: String, from notePath: String) -> VaultItem? {
        resolve(markdownPath: destination, from: notePath, fallingBackToName: true)
    }

    /// Without the fallback to the file's name, a link whose path no longer matches resolves to nothing. That
    /// tells a link that needs its path rewritten after a move.
    func resolve(markdownPath destination: String, from notePath: String, fallingBackToName: Bool) -> VaultItem? {
        guard let destination = MarkdownLinkDestination(destination) else { return nil }
        return resolve(target: destination.path, from: notePath, fallingBackToName: fallingBackToName)
    }

    /// The file at the vault path `path`, extension included, ignoring case and Unicode normalization.
    func file(atPath path: String) -> VaultItem? {
        let path = Self.normalized(path)
        if let entry = entriesByPath[path], entry.fullPath == path {
            return entry.file
        }
        // A note's path without `.md` can take the key first, as for `Nota.md.md` beside `Nota.md`.
        return entriesByName[Self.fileName(in: path)]?.first { $0.fullPath == path }?.file
    }

    /// The file a link in a base cell opens, and the heading or block to open it at. Nil when no file matches.
    ///
    /// `link(file)` and `file.asLink()` give a file's vault path without its extension. That path can hold `#`
    /// or `|`, and for an attachment, base or canvas it isn't a target a wikilink resolves. A formula such as
    /// `link("Note#Plan")` can also put a heading in the target. So the target counts first as a file's path
    /// without its extension, then as a link written by hand, and only then as a wikilink's text.
    public func resolve(baseCellLink target: String) -> (file: VaultItem, subpath: LinkSubpath?)? {
        if let file = file(atPathWithoutExtension: target) ?? resolve(WikiLink(target: target)) {
            return (file, nil)
        }
        let parsed = InlineScanner.matches(in: "[[\(target)]]").first.flatMap { match -> WikiLink? in
            guard case .wikiLink(let link) = match.kind else { return nil }
            return link
        }
        guard let parsed, let file = resolve(parsed) else { return nil }
        return (file, parsed.subpath)
    }

    /// A note before any other file at that path.
    private func file(atPathWithoutExtension target: String) -> VaultItem? {
        let target = Self.normalized(target)
        if let entry = entriesByPath[target] {
            return entry.file
        }
        return entriesByPath.values
            .filter { ($0.fullPath as NSString).deletingPathExtension == target }
            .min(by: Entry.comesFirst)?.file
    }

    /// The shortest target that points to `file` from any note: its name when no other file has it, or else its
    /// vault path. Notes leave out `.md`. Obsidian's shortest link format writes the same.
    public func linkTarget(for file: VaultItem) -> String {
        let name = file.kind == .note ? file.name : file.url.lastPathComponent
        return entriesByName[Self.normalized(name)]?.count == 1 ? name : Self.linkPath(of: file)
    }

    /// The path as a wikilink writes it: notes without `.md`, other files with their extension.
    static func linkPath(of file: VaultItem) -> String {
        file.kind == .note ? String(file.path.dropLast(3)) : file.path
    }

    /// The file a link from the index points to. `notePath` is the note that holds the link.
    public func resolve(_ link: IndexedLink, from notePath: String) -> VaultItem? {
        switch link.source {
        case .wikiLink, .property: resolve(WikiLink(target: link.target, heading: link.subpath), from: notePath)
        case .markdownLink: resolve(markdownPath: link.target, from: notePath)
        }
    }

    private func resolve(target: String, from sourcePath: String?, fallingBackToName: Bool = false) -> VaultItem? {
        let target = Self.normalized(target)
        guard !target.isEmpty else {
            return sourcePath.flatMap { entriesByPath[Self.normalized($0)]?.file }
        }
        if let entry = match(for: target, from: sourcePath) {
            return entry.file
        }
        guard fallingBackToName else { return nil }
        return match(for: Self.fileName(in: target), from: sourcePath)?.file
    }

    /// Steps 2 to 5 of the type's order. `target` is normalized.
    private func match(for target: String, from sourcePath: String?) -> Entry? {
        let candidates = entriesByName[Self.fileName(in: target)] ?? []
        // Most links name a file no other file shares. Backlinks resolve every link in the vault, so the
        // source's folder, which costs a normalization, is only worked out for the others.
        if candidates.count <= 1, !target.contains("/") {
            return candidates.first
        }

        var path = target
        var folder = sourcePath.map { Self.folder(of: Self.normalized($0)) } ?? ""
        if path.hasPrefix("./") || path.hasPrefix("../") {
            (path, folder) = Self.path(path, relativeTo: folder)
            if let entry = entriesByPath[path] { return entry }
        }
        if path.hasPrefix("/") {
            path.removeFirst()
        }
        if let entry = entriesByPath[path] { return entry }
        guard !target.hasPrefix("/") else { return nil }

        let matches = candidates.filter { $0.linkPath.hasSuffix(path) || $0.fullPath.hasSuffix(path) }
        return matches.first { $0.fullPath.hasPrefix(folder) } ?? matches.first
    }

    /// A target that starts with `./` or `../`, read from `folder` the way Obsidian does: the path from the vault
    /// folder, and the folder the leading `./` or `../` steps end in, with a trailing slash. Only those leading
    /// steps count, and `../` stops at the vault folder.
    private static func path(_ target: String, relativeTo folder: String) -> (path: String, folder: String) {
        var target = Substring(target)
        var folder = Substring(folder)
        if target.hasPrefix("./../") {
            target = target.dropFirst(2)
        }
        if target.hasPrefix("./") {
            target = target.dropFirst(2)
        } else {
            while target.hasPrefix("../") {
                target = target.dropFirst(3)
                folder = folder[..<(folder.lastIndex(of: "/") ?? folder.startIndex)]
            }
        }
        let prefix = folder.isEmpty ? "" : folder + "/"
        return (prefix + target, prefix)
    }

    /// Obsidian matches links case-insensitively. Names are NFC-normalized too, since file
    /// names on disk can be decomposed.
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func fileName(in path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    /// Everything before the last slash, or nothing for a file in the vault folder.
    private static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }
}

/// A Markdown link's destination inside the vault, percent-decoded: `Projetos/Roteiro%20do%20app.md#Fase%201` is
/// the path `Projetos/Roteiro do app.md` and the heading `Fase 1`.
public struct MarkdownLinkDestination: Equatable, Sendable {
    /// Empty for a link to a heading in the same note, as in `#Fase%201`.
    public let path: String
    /// Everything after the first `#`, like `WikiLink.heading`.
    public let heading: String?

    /// Nil for a link with a scheme, such as `https:` or `obsidian:`, which points outside the vault.
    public init?(_ destination: String) {
        guard URL(string: destination)?.scheme == nil else { return nil }
        let (path, heading) = destination[...].splitOnce("#")
        self.path = Self.decoded(path)
        self.heading = heading.map(Self.decoded)
    }

    public var subpath: LinkSubpath? {
        heading.flatMap(LinkSubpath.init)
    }

    /// A stray `%`, as in `100%.md`, leaves the text as written.
    private static func decoded(_ text: Substring) -> String {
        text.removingPercentEncoding ?? String(text)
    }
}
