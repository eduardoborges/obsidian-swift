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
/// Links and tags inside code don't count, as in Obsidian. Links and tags inside a `%%comment%%` do count, but its
/// headings and block ids don't.
public struct NoteMetadata: Equatable, Sendable {
    public struct Heading: Equatable, Sendable {
        public let level: Int
        /// As reading view shows it, without its Markdown: `Fase 2` for `## Fase **2**`.
        public let text: String
        /// As the note writes it: `Fase **2**`. A link to the heading names it this way, since `text` also has
        /// curly quotes where the note has straight ones.
        public let written: String

        public init(level: Int, text: String, written: String? = nil) {
            self.level = level
            self.text = text
            self.written = written ?? text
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
        self.init(scan: scan, properties: properties)
    }

    /// From a scan that already ran, which the index keeps for backlinks too.
    init(scan: BodyScan, properties: [String: BaseValue]) {
        links = scan.links.map(\.link) + Self.propertyLinks(in: properties)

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

    /// Sorted by key, then in list order.
    static func propertyLinks(in properties: [String: BaseValue]) -> [IndexedLink] {
        properties.sorted { $0.key < $1.key }.flatMap { key, value in
            values(of: value).compactMap { value in
                guard case .link(let link) = value else { return nil }
                return IndexedLink(source: .property(key: key), target: link.target, subpath: link.subpath)
            }
        }
    }

    private static func values(of value: BaseValue) -> [BaseValue] {
        if case .list(let list) = value { list } else { [value] }
    }
}

/// Walks a note once for its headings and Markdown links, then finds its wikilinks, tags and block ids
/// outside code. It keeps where each link and tag sits, so backlinks can show a link in its line and skip
/// links and code when they look for plain mentions.
struct BodyScan {
    let note: ParsedNote
    private(set) var headings: [NoteMetadata.Heading] = []
    /// In the order they appear.
    private(set) var links: [(range: Range<String.Index>, link: IndexedLink)] = []
    private(set) var tags: [String] = []
    private(set) var blockIDs: [String] = []
    /// Code, HTML and the frontmatter.
    private(set) var excluded: [Range<String.Index>] = []
    /// Every link, web links included, every reference definition, tag and block id, and every callout's
    /// `[!type]`: text that isn't a plain mention of a note.
    private(set) var syntax: [Range<String.Index>] = []
    /// `[[…]]` in the frontmatter, where property links sit.
    private(set) var frontmatterLinks: [(range: Range<String.Index>, link: WikiLink)] = []
    private let comments: CommentRanges<String.Index>

    init(note: ParsedNote) {
        self.note = note
        comments = CommentRanges(ranges: note.commentsOutsideFormulas())
        if let frontmatter = note.frontmatter {
            excluded.append(frontmatter.blockRange)
        }
    }

    mutating func run() {
        visit(note.document)
        for match in InlineScanner.matches(in: note.text) {
            if let frontmatter = note.frontmatter, frontmatter.blockRange.contains(match.range.lowerBound) {
                if case .wikiLink(let link) = match.kind {
                    frontmatterLinks.append((match.range, link))
                }
                continue
            }
            guard !isExcluded(match.range) else { continue }
            switch match.kind {
            case .wikiLink(let link):
                syntax.append(match.range)
                links.append((match.range, IndexedLink(source: .wikiLink, target: link.target, subpath: link.heading, isEmbed: link.isEmbed)))
            case .tag(let tag):
                syntax.append(match.range)
                tags.append(tag)
            case .url:
                // A bare URL links outside the vault, and a note's name in it still counts as a mention.
                break
            }
        }
        links.sort { $0.range.lowerBound < $1.range.lowerBound }
        for match in note.text.matches(of: Self.blockIDPattern) where !isExcluded(match.range) {
            syntax.append(match.range)
            // A block id in a comment names no block.
            if !comments.holds(match.output.id.startIndex) {
                blockIDs.append(String(match.output.id))
            }
        }
        // The parser leaves reference definitions out of the tree, so they're found in the text.
        if note.text.contains("]:") {
            for match in note.text.matches(of: Self.referenceDefinitionPattern) where !isExcluded(match.range) {
                syntax.append(match.range)
            }
        }
    }

    private mutating func visit(_ markup: Markup) {
        let range = markup.range.flatMap(note.map.range(of:))
        switch markup {
        case let heading as Markdown.Heading:
            // A heading in a comment is text, but its links still count.
            if let range, comments.holds(range.lowerBound) { break }
            let written = range.map { AnchorLocator.writtenText(of: note.text[$0]).trimmingCharacters(in: .whitespaces) }
            headings.append(.init(level: heading.level, text: heading.plainText.trimmingCharacters(in: .whitespaces), written: written))
        case is InlineCode, is CodeBlock, is HTMLBlock, is InlineHTML:
            if let range { excluded.append(range) }
            return
        case let link as Markdown.Link:
            add(destination: link.destination, at: range, isEmbed: false)
        case let image as Markdown.Image:
            add(destination: image.source, at: range, isEmbed: true)
        case is BlockQuote:
            if let range, let marker = note.text[range].prefixMatch(of: Self.calloutMarker) {
                syntax.append(marker.range)
            }
        default:
            break
        }
        for child in markup.children {
            visit(child)
        }
    }

    /// Only links into the vault: anything with a scheme, like `https:`, points elsewhere.
    private mutating func add(destination: String?, at range: Range<String.Index>?, isEmbed: Bool) {
        guard let range else { return }
        syntax.append(range)
        guard let destination, !destination.isEmpty, URL(string: destination)?.scheme == nil else { return }
        let (target, subpath) = destination[...].splitOnce("#")
        links.append((range, IndexedLink(source: .markdownLink, target: String(target), subpath: subpath.map(String.init), isEmbed: isEmbed)))
    }

    private func isExcluded(_ range: Range<String.Index>) -> Bool {
        excluded.contains { $0.overlaps(range) }
    }

    /// `> [!info]` at the start of a quote, with the marks of any quote nested in it.
    nonisolated(unsafe) private static let calloutMarker = /[ \t]*(?:>[ \t]*)+\[![A-Za-z][\w-]*\][+-]?/

    /// `[label]: destination` takes its whole line. A footnote, `[^1]: text`, is prose.
    nonisolated(unsafe) private static let referenceDefinitionPattern = /(?m)^[ \t>]*\[(?!\^)[^\]\n]+\]:.*$/

    /// Obsidian's block ids end a line: `Some text ^id`, or `^id` alone on the line after a table or quote.
    nonisolated(unsafe) static let blockIDPattern = /(?m)(?:^|[ \t])\^(?<id>[A-Za-z0-9-]+)[ \t]*$/
}
