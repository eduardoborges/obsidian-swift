import Foundation

/// A place in a note that points to another file: a link, or a note's name written as plain text.
public struct Mention: Equatable, Sendable {
    /// Where it sits in the source note, in UTF-16 units, the way `NSTextView` counts.
    public let range: NSRange
    /// The zero-based line it starts on.
    public let line: Int
    /// As written: `[[Treino#Semana atual]]` for a link, `treino` for a plain mention.
    public let text: String
    /// The rest of its line on either side, trimmed, and cut short on a long line.
    public let before: String
    public let after: String
}

/// The mentions found in one note.
public struct MentionGroup: Equatable, Sendable, Identifiable {
    public let source: VaultItem
    /// In the order they appear.
    public let mentions: [Mention]

    public var id: String { source.path }
}

/// What points to a file, like Obsidian's backlinks pane.
public struct Backlinks: Equatable, Sendable {
    /// Notes with wikilinks, Markdown links, embeds or property links that `LinkResolver` resolves to the
    /// file, the same way a click on the link does. Links to its headings and blocks count, and so do links
    /// that show other text, like `[[Bem-vindo|Obsidian]]`.
    public let linked: [MentionGroup]

    public static let none = Backlinks(linked: [])

    init(linked: [MentionGroup]) {
        self.linked = linked
    }

    /// Looks through every note in `entries` but `file` itself.
    public init(to file: VaultItem, in entries: [String: VaultIndex.Entry], resolver: LinkResolver) {
        let sources = entries.values.filter { $0.item.kind == .note && $0.item.path != file.path }
        linked = sources.compactMap { entry in
            guard let scan = entry.scan else { return nil }
            let mentions = scan.links
                .filter { resolver.resolve($0.link, from: entry.item.path)?.path == file.path }
                .map { scan.mention(at: $0.range) }
            return mentions.isEmpty ? nil : MentionGroup(source: entry.item, mentions: mentions)
        }
        .sorted(by: MentionGroup.byName)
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
public struct OutgoingLink: Equatable, Sendable, Identifiable {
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
/// for every note, since parsing the notes that link to a file again took a few milliseconds each.
struct NoteScan {
    let text: String
    /// Body and property links, in the order they appear.
    let links: [(range: Range<String.Index>, link: IndexedLink)]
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
        lines = scan.note.map
    }

    func mention(at range: Range<String.Index>) -> Mention {
        let line = lines.line(of: range.lowerBound)
        let lineStart = lines.contentRange(ofLine: line).lowerBound
        // A Markdown link can run onto the next line. The context then goes on to the end of that line.
        let lineEnd = lines.contentRange(ofLine: lines.line(of: range.upperBound)).upperBound
        return Mention(
            range: NSRange(range, in: text),
            line: line,
            text: String(text[range]),
            before: Self.shortened(text[lineStart..<range.lowerBound].drop(while: \.isWhitespace), keepingEnd: true),
            after: Self.shortened(text[range.upperBound..<max(range.upperBound, lineEnd)].dropLast(while: \.isWhitespace), keepingEnd: false)
        )
    }

    /// A paragraph is a single line in Markdown, so the context around a mention is cut to a few words.
    private static let contextLength = 80

    private static func shortened(_ text: Substring, keepingEnd: Bool) -> String {
        guard text.count > contextLength else { return String(text) }
        return keepingEnd ? "…" + text.suffix(contextLength) : text.prefix(contextLength) + "…"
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

extension IndexedLink {
    var isProperty: Bool {
        if case .property = source { true } else { false }
    }
}
