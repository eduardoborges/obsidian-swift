import Foundation
import Markdown

/// A link from a note to another file, with its target as written, before it is resolved.
public struct IndexedLink: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        /// `[[Note]]` or `![[Note]]`.
        case wikiLink
        /// `[label](Note.md)` or `![alt](image.png)`.
        case markdownLink
        /// A property such as `related: "[[Note]]"`.
        case property(key: String)
    }

    public let source: Source
    /// `Saúde/Treino` for `[[Saúde/Treino#Semana atual|treino]]`, `Projetos/Roteiro%20do%20app.md` for a Markdown link.
    /// Empty for a link to a heading in the same note.
    public let target: String
    /// The heading or `^block` after `#`.
    public let subpath: String?
    public let isEmbed: Bool

    public init(source: Source, target: String, subpath: String? = nil, isEmbed: Bool = false) {
        self.source = source
        self.target = target
        self.subpath = subpath
        self.isEmbed = isEmbed
    }
}

/// What a note links to and how it can be found: its tags, headings, block ids and aliases.
/// Links and tags inside code don't count, as in Obsidian.
public struct NoteMetadata: Equatable, Sendable {
    public struct Heading: Equatable, Sendable {
        public let level: Int
        public let text: String

        public init(level: Int, text: String) {
            self.level = level
            self.text = text
        }
    }

    /// In the order they appear, then the links in properties.
    public let links: [IndexedLink]
    /// Without `#` and as written: `ideia/visual`. Frontmatter tags come first, and a tag written twice,
    /// in any case, is listed once.
    public let tags: [String]
    public let headings: [Heading]
    /// Without `^`: `rss` for a line ending in `^rss`.
    public let blockIDs: [String]
    public let aliases: [String]

    /// The tags with every parent of a nested tag: `ideia/visual` also counts as `ideia`.
    public var nestedTags: [String] {
        var seen: Set<String> = []
        return tags.flatMap { tag in
            let parts = tag.split(separator: "/")
            return parts.indices.map { parts[...$0].joined(separator: "/") }
        }.filter { seen.insert($0.lowercased()).inserted }
    }

    public init(text: String) {
        self.init(text: text, properties: BaseRecord.properties(in: text).values)
    }

    /// `properties` are the note's frontmatter, already parsed for its base record.
    init(text: String, properties: [String: BaseValue]) {
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()

        var links = scan.links.sorted { $0.position < $1.position }.map(\.link)
        for (key, value) in properties.sorted(by: { $0.key < $1.key }) {
            for case .link(let target) in Self.values(of: value) {
                links.append(IndexedLink(source: .property(key: key), target: target))
            }
        }
        self.links = links

        let frontmatterTags = Self.strings(in: properties, keys: ["tags", "tag"])
            // A tag can't hold a space or a comma, so either one separates two tags, in a list item too.
            .flatMap { $0.split(whereSeparator: { $0 == "," || $0.isWhitespace }) }
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : String($0) }
            .filter { $0.contains(where: { !$0.isNumber }) }
        var seenTags: Set<String> = []
        tags = (frontmatterTags + scan.tags).filter { seenTags.insert($0.lowercased()).inserted }

        headings = scan.headings
        blockIDs = scan.blockIDs
        aliases = Self.strings(in: properties, keys: ["aliases", "alias"], splittingTextOn: ",")
    }

    /// The entries under `keys`, as text. Obsidian also reads the singular key, in any case. A list holds one
    /// entry per item. A text value can hold several, split on `separator`, the way older vaults wrote them.
    private static func strings(in properties: [String: BaseValue], keys: Set<String>, splittingTextOn separator: Character? = nil) -> [String] {
        properties
            .filter { keys.contains($0.key.lowercased()) }
            .sorted { $0.key < $1.key }
            .flatMap { property -> [String] in
                switch property.value {
                case .list(let items): items.map(\.text)
                case .string(let text): separator.map { text.split(separator: $0).map(String.init) } ?? [text]
                case let value: [value.text]
                }
            }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func values(of value: BaseValue) -> [BaseValue] {
        if case .list(let list) = value { list } else { [value] }
    }
}

/// Walks a note once for its headings and Markdown links, then finds its wikilinks, tags and block ids
/// outside code.
private struct BodyScan {
    let note: ParsedNote
    var headings: [NoteMetadata.Heading] = []
    var links: [(position: String.Index, link: IndexedLink)] = []
    var tags: [String] = []
    var blockIDs: [String] = []
    /// Code, HTML and the frontmatter.
    private var excluded: [Range<String.Index>] = []

    init(note: ParsedNote) {
        self.note = note
        if let frontmatter = note.frontmatter {
            excluded.append(frontmatter.blockRange)
        }
    }

    mutating func run() {
        visit(note.document)
        for match in InlineScanner.matches(in: note.text) where !isExcluded(match.range) {
            switch match.kind {
            case .wikiLink(let link):
                links.append((match.range.lowerBound, IndexedLink(source: .wikiLink, target: link.target, subpath: link.heading, isEmbed: link.isEmbed)))
            case .tag(let tag):
                tags.append(tag)
            }
        }
        blockIDs = note.text.matches(of: Self.blockIDPattern).compactMap { match in
            isExcluded(match.range) ? nil : String(match.output.id)
        }
    }

    private mutating func visit(_ markup: Markup) {
        let range = markup.range.flatMap(note.map.range(of:))
        switch markup {
        case let heading as Markdown.Heading:
            headings.append(.init(level: heading.level, text: heading.plainText.trimmingCharacters(in: .whitespaces)))
        case is InlineCode, is CodeBlock, is HTMLBlock, is InlineHTML:
            if let range { excluded.append(range) }
            return
        case let link as Markdown.Link:
            add(destination: link.destination, at: range, isEmbed: false)
        case let image as Markdown.Image:
            add(destination: image.source, at: range, isEmbed: true)
        default:
            break
        }
        for child in markup.children {
            visit(child)
        }
    }

    /// Only links into the vault: anything with a scheme, like `https:`, points elsewhere.
    private mutating func add(destination: String?, at range: Range<String.Index>?, isEmbed: Bool) {
        guard let destination, !destination.isEmpty, let range, URL(string: destination)?.scheme == nil else { return }
        let (target, subpath) = destination[...].splitOnce("#")
        links.append((range.lowerBound, IndexedLink(source: .markdownLink, target: String(target), subpath: subpath.map(String.init), isEmbed: isEmbed)))
    }

    private func isExcluded(_ range: Range<String.Index>) -> Bool {
        excluded.contains { $0.overlaps(range) }
    }

    /// Obsidian's block ids end a line: `Some text ^id`, or `^id` alone on the line after a table or quote.
    nonisolated(unsafe) private static let blockIDPattern = /(?m)(?:^|[ \t])\^(?<id>[A-Za-z0-9-]+)[ \t]*$/
}
