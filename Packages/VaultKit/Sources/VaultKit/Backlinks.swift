import Foundation
import Markdown

/// A place in a note that points to another file: a link, or a note's name written as plain text.
public struct Mention: Hashable, Sendable {
    /// The id of the canvas text card it sits in. `nil` in a note.
    public let card: String?
    /// Where it sits in the source note or card, in UTF-16 units, the way `NSTextView` counts.
    public let range: NSRange
    /// The zero-based line it starts on.
    public let line: Int
    /// As written: `[[Treino#Semana atual]]` for a link, `treino` for a plain mention.
    public let text: String
    /// The rest of its line on either side, trimmed, and cut short on a long line.
    public let before: String
    public let after: String
}

/// Why a plain mention can't become a link.
public enum LinkingError: Error, Equatable {
    /// The text at the mention isn't a plain mention any more, as when the list was found before another
    /// mention in the same note became a link.
    case textChanged
    /// A wikilink can't hold the target or the text, as with `[`, `]`, `|`, `#` or `^`.
    case unlinkableName
    /// A `!` right before the mention would make the link an embed.
    case wouldEmbed
}

extension Mention {
    /// The source note's `text` with this plain mention turned into a link to `note`: `[[Treino]]`, or
    /// `[[Treino|treino]]` when the mention is written another way, as with a different case or an alias.
    public func linking(to note: VaultItem, in text: String, resolver: LinkResolver) throws(LinkingError) -> String {
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()
        guard let range = Range(range, in: text), text[range] == self.text,
              NoteScan(scan, propertyLinks: []).isPlainMention(range, of: self.text) else { throw .textChanged }
        let target = resolver.linkTarget(for: note)
        let reserved: Set<Character> = ["[", "]", "|", "#", "^"]
        guard !target.contains(where: reserved.contains), !self.text.contains(where: reserved.contains) else { throw .unlinkableName }
        if range.lowerBound > text.startIndex, text[text.index(before: range.lowerBound)] == "!" { throw .wouldEmbed }

        // A table cell ends at a bare pipe, so a link inside a table escapes it.
        let pipe = Self.isInTable(range, in: scan.note) ? "\\|" : "|"
        var linked = text
        linked.replaceSubrange(range, with: self.text == target ? "[[\(target)]]" : "[[\(target)\(pipe)\(self.text)]]")
        return linked
    }

    private static func isInTable(_ range: Range<String.Index>, in note: ParsedNote) -> Bool {
        func contains(_ markup: Markup) -> Bool {
            if markup is Markdown.Table {
                return markup.range.flatMap(note.map.range(of:))?.contains(range.lowerBound) ?? false
            }
            return markup.children.contains(where: contains)
        }
        return contains(note.document)
    }
}

/// The mentions found in one note.
public struct MentionGroup: Equatable, Sendable, Identifiable {
    public let source: VaultItem
    /// In the order they appear, and for a canvas card by card. Empty for a canvas that points to the file only
    /// through a file card or a group's background, which have no text to show.
    public let mentions: [Mention]

    public var id: String { source.path }
}

/// What points to a file, like Obsidian's backlinks pane.
public struct Backlinks: Equatable, Sendable {
    /// Notes with wikilinks, Markdown links, embeds or property links that `LinkResolver` resolves to the
    /// file, the same way a click on the link does. Links to its headings and blocks count, and so do links
    /// that show other text, like `[[Bem-vindo|Obsidian]]`. As in Obsidian, canvases count too: the links and
    /// embeds in their text cards, and the file cards and group backgrounds that show the file.
    public let linked: [MentionGroup]
    /// For a note: its name or one of its aliases written as plain text, ignoring case, as a whole word.
    /// Links and reference definitions, web addresses, tags, block ids, a callout's type, code, HTML blocks,
    /// inline HTML tags and the frontmatter don't count, but text between inline tags does.
    public let unlinked: [MentionGroup]

    public static let none = Backlinks(linked: [], unlinked: [])

    init(linked: [MentionGroup], unlinked: [MentionGroup]) {
        self.linked = linked
        self.unlinked = unlinked
    }

    /// Looks through every note and canvas in `entries` but `file` itself.
    public init(to file: VaultItem, in entries: [String: VaultIndex.Entry], resolver: LinkResolver) {
        let sources = entries.values.filter { $0.item.kind == .note && $0.item.path != file.path }
        let notes = sources.compactMap { entry -> MentionGroup? in
            guard let scan = entry.scan else { return nil }
            let mentions = scan.links
                .filter { resolver.resolve($0.link, from: entry.item.path)?.path == file.path }
                .map { scan.mention(at: $0.range) }
            return mentions.isEmpty ? nil : MentionGroup(source: entry.item, mentions: mentions)
        }
        let canvases = entries.values.compactMap { entry -> MentionGroup? in
            guard entry.item.path != file.path, let canvas = entry.canvas,
                  let mentions = canvas.mentions(of: file, from: entry.item, resolver: resolver) else { return nil }
            return MentionGroup(source: entry.item, mentions: mentions)
        }
        linked = (notes + canvases).sorted(by: MentionGroup.byName)

        guard file.kind == .note else {
            unlinked = []
            return
        }
        let names = Self.names(of: file, aliases: entries[file.path]?.metadata?.aliases ?? [])
        unlinked = sources.compactMap { entry in
            guard let scan = entry.scan else { return nil }
            let mentions = scan.plainMentions(of: names)
            return mentions.isEmpty ? nil : MentionGroup(source: entry.item, mentions: mentions)
        }
        .sorted(by: MentionGroup.byName)
    }

    /// The note's name and aliases, longest first, so where an alias holds the name the alias wins.
    private static func names(of file: VaultItem, aliases: [String]) -> [String] {
        var seen: Set<String> = []
        return ([file.name] + aliases)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert(LinkResolver.normalized($0)).inserted }
            .sorted { $0.count > $1.count }
    }
}

extension MentionGroup {
    /// By note name, the way the sidebar sorts them.
    static func byName(_ lhs: MentionGroup, _ rhs: MentionGroup) -> Bool {
        switch lhs.source.name.localizedStandardCompare(rhs.source.name) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs.source.path < rhs.source.path
        }
    }
}

/// A file a note links to, or a target that matches no file yet.
public struct OutgoingLink: Hashable, Sendable, Identifiable {
    /// `nil` when no file in the vault matches.
    public let file: VaultItem?
    /// The first link's target as written, without a heading: `Saúde/Treino`. A Markdown link's path is
    /// decoded: `Projetos/Roteiro do app.md`.
    public let target: String
    /// Every link to the same file, or to the same missing target, in the order they appear.
    public let mentions: [Mention]

    public var id: String {
        Self.key(file: file, target: target)
    }

    private static func key(file: VaultItem?, target: String) -> String {
        file.map { "file:\($0.path)" } ?? "missing:\(LinkResolver.normalized(target))"
    }

    /// The links in a note's text, one entry per file they point to, in the order the files are first
    /// linked. Links to a heading in the same note are left out.
    public static func links(in text: String, at notePath: String, resolver: LinkResolver) -> [OutgoingLink] {
        let propertyLinks = NoteMetadata.propertyLinks(in: BaseRecord.properties(in: text).values)
        let scan = NoteScan(text: text, propertyLinks: propertyLinks)

        var order: [String] = []
        var targets: [String: (file: VaultItem?, target: String, mentions: [Mention])] = [:]
        for (range, link) in scan.links where !link.target.isEmpty {
            let file = resolver.resolve(link, from: notePath)
            let target = link.source == .markdownLink ? link.target.removingPercentEncoding ?? link.target : link.target
            let key = Self.key(file: file, target: target)
            if targets[key] == nil {
                order.append(key)
                targets[key] = (file, target, [])
            }
            targets[key]?.mentions.append(scan.mention(at: range))
        }
        return order.compactMap { targets[$0] }.map { OutgoingLink(file: $0.file, target: $0.target, mentions: $0.mentions) }
    }
}

extension VaultIndex {
    /// What links to `file`, from every note the index holds.
    public func backlinks(to file: VaultItem, resolver: LinkResolver) -> Backlinks {
        Backlinks(to: file, in: allEntries, resolver: resolver)
    }
}

/// A note's text with where its links sit, so a mention can show the line it is on. The index keeps one
/// for every note. Finding backlinks then doesn't parse the linking notes again, which costs a few
/// milliseconds each.
struct NoteScan {
    let text: String
    /// Body and property links, in the order they appear.
    let links: [(range: Range<String.Index>, link: IndexedLink)]
    /// Code, HTML, the frontmatter, links and tags: where a note's name isn't a plain mention.
    private let nonProse: [Range<String.Index>]
    /// The text in lowercase NFC, like `LinkResolver.normalized`, to rule a note out before the slower
    /// case-insensitive search.
    let foldedText: String
    private let lines: SourceMap

    init(text: String, propertyLinks: [IndexedLink]) {
        var scan = BodyScan(note: ParsedNote(text))
        scan.run()
        self.init(scan, propertyLinks: propertyLinks)
    }

    /// `propertyLinks` are the note's links in properties, which the body scan can't see.
    init(_ scan: BodyScan, propertyLinks: [IndexedLink]) {
        // Each property link takes the first `[[…]]` in the frontmatter with its target that no other has taken.
        var frontmatterLinks = scan.frontmatterLinks
        let placedProperties = propertyLinks.compactMap { link -> (range: Range<String.Index>, link: IndexedLink)? in
            guard let index = frontmatterLinks.firstIndex(where: { $0.link.target == link.target }) else { return nil }
            return (frontmatterLinks.remove(at: index).range, link)
        }

        text = scan.note.text
        links = (placedProperties + scan.links).sorted { $0.range.lowerBound < $1.range.lowerBound }
        nonProse = scan.excluded + scan.syntax
        foldedText = LinkResolver.normalized(text)
        lines = scan.note.map
    }

    /// Each place where one of `names` is written as plain text, in the order they appear.
    func plainMentions(of names: [String]) -> [Mention] {
        var found: [Range<String.Index>] = []
        for name in names where Self.mayHoldWholeWord(LinkResolver.normalized(name), in: foldedText) {
            var searchStart = text.startIndex
            while let range = text.range(of: name, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                searchStart = range.upperBound
                guard isPlainMention(range, of: name), !found.contains(where: { $0.overlaps(range) }) else { continue }
                found.append(range)
            }
        }
        return found.sorted { $0.lowerBound < $1.lowerBound }.map { mention(at: $0) }
    }

    /// Whether `name`, found at `range`, is a whole word in the note's prose.
    func isPlainMention(_ range: Range<String.Index>, of name: String) -> Bool {
        isWholeWord(range, name: name) && !nonProse.contains(where: { $0.overlaps(range) }) && !isInsideBareURL(range)
    }

    /// `Treino` in "Treino de pernas", but not in "Treinos". A name that starts or ends with a symbol,
    /// like an emoji, needs no break on that side.
    private func isWholeWord(_ range: Range<String.Index>, name: String) -> Bool {
        // A case-insensitive search can end inside a character, before an accent written as its own scalar.
        guard range.lowerBound.samePosition(in: text) != nil, range.upperBound.samePosition(in: text) != nil else { return false }
        if let first = name.first, first.isWordCharacter, range.lowerBound > text.startIndex,
           text[text.index(before: range.lowerBound)].isWordCharacter {
            return false
        }
        if let last = name.last, last.isWordCharacter, range.upperBound < text.endIndex, text[range.upperBound].isWordCharacter {
            return false
        }
        return true
    }

    /// Obsidian shows a bare `https://…` as a link, but the Markdown parser leaves it as text.
    private func isInsideBareURL(_ range: Range<String.Index>) -> Bool {
        let start = text[..<range.lowerBound].lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex
        let end = text[range.upperBound...].firstIndex(where: \.isWhitespace) ?? text.endIndex
        return text[start..<end].contains("://")
    }

    /// `card` is the id of the canvas text card this scan reads, if any.
    func mention(at range: Range<String.Index>, card: String? = nil) -> Mention {
        let line = lines.line(of: range.lowerBound)
        let lineStart = lines.contentRange(ofLine: line).lowerBound
        // A Markdown link can run onto the next line. The context then goes on to the end of that line.
        let lineEnd = lines.contentRange(ofLine: lines.line(of: range.upperBound)).upperBound
        return Mention(
            card: card,
            range: NSRange(range, in: text),
            line: line,
            text: String(text[range]),
            before: Self.shortened(text[lineStart..<range.lowerBound].drop(while: \.isWhitespace), keepingEnd: true),
            after: Self.shortened(text[range.upperBound..<max(range.upperBound, lineEnd)].dropLast(while: \.isWhitespace), keepingEnd: false)
        )
    }

    /// The case-insensitive search runs at about 30 MB/s, and each note's backlinks search the whole vault.
    /// A byte comparison first leaves it only the few notes that hold the name.
    static func bytes(of haystack: String, contain needle: String) -> Bool {
        var haystack = haystack
        var needle = needle
        return haystack.withUTF8 { haystack in
            needle.withUTF8 { needle in
                memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count) != nil
            }
        }
    }

    /// Whether `needle` appears in `haystack` at least once with no ASCII letter, digit or `_` right next to
    /// it, on each side where `needle` itself starts or ends with one. This rules a note out before the
    /// slower case-insensitive search, which would otherwise run on every note when one name begins many
    /// others (`Nota 1` in `Nota 10`). Any other byte counts as a break, so a note that passes may still
    /// have no mention. It runs once per note on every backlinks lookup, so it works on raw bytes.
    static func mayHoldWholeWord(_ needle: String, in haystack: String) -> Bool {
        var haystack = haystack
        var needle = needle
        return haystack.withUTF8 { haystack in
            needle.withUTF8 { needle in
                guard let first = needle.first, let last = needle.last, let start = haystack.baseAddress else { return false }
                var offset = 0
                while let hit = memmem(start + offset, haystack.count - offset, needle.baseAddress, needle.count) {
                    let lower = start.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                    let upper = lower + needle.count
                    let joinsBefore = lower > 0 && first.isASCIIWordByte && haystack[lower - 1].isASCIIWordByte
                    let joinsAfter = upper < haystack.count && last.isASCIIWordByte && haystack[upper].isASCIIWordByte
                    if !joinsBefore && !joinsAfter { return true }
                    offset = lower + 1
                }
                return false
            }
        }
    }

    /// A paragraph is a single line in Markdown, so the context around a mention is cut to a few words.
    private static let contextLength = 80

    private static func shortened(_ text: Substring, keepingEnd: Bool) -> String {
        guard text.count > contextLength else { return String(text) }
        return keepingEnd ? "…" + text.suffix(contextLength) : text.prefix(contextLength) + "…"
    }
}

private extension Character {
    var isWordCharacter: Bool {
        isLetter || isNumber || self == "_"
    }
}

private extension UInt8 {
    var isASCIIWordByte: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self) || self == UInt8(ascii: "_")
    }
}

private extension Substring {
    func dropLast(while predicate: (Character) -> Bool) -> Substring {
        var result = self
        while let last = result.last, predicate(last) {
            result.removeLast()
        }
        return result
    }
}

extension CanvasContents {
    /// The links and embeds in text cards that point to `file`, or `nil` when nothing in the canvas does. A file
    /// card or a group background that shows `file` brings the canvas in without a mention.
    func mentions(of file: VaultItem, from canvas: VaultItem, resolver: LinkResolver) -> [Mention]? {
        let mentions = textCards.flatMap { card in
            card.scan.links
                .filter { resolver.resolve($0.link, from: canvas.path)?.path == file.path }
                .map { card.scan.mention(at: $0.range, card: card.id) }
        }
        guard mentions.isEmpty else { return mentions }
        let shown = filePaths.contains { resolver.resolve(WikiLink(target: $0), from: canvas.path)?.path == file.path }
        return shown ? [] : nil
    }
}

extension IndexedLink {
    var isProperty: Bool {
        if case .property = source { true } else { false }
    }
}
