import Foundation

/// What the vault index keeps of a canvas, as Obsidian's canvas index does: each text card read the way a note
/// is, for search and backlinks, and the files that file cards and group backgrounds show.
struct CanvasContents: Sendable {
    struct TextCard: Sendable {
        let id: String
        /// The card's Markdown, with where its links sit.
        let scan: NoteScan
        /// From a frontmatter at the top of the card, which Obsidian reads as a note's.
        let properties: [String: BaseValue]
        let tags: [String]
    }

    /// Top to bottom, then left to right, the order Obsidian lists what they match.
    let textCards: [TextCard]
    /// What file cards and group backgrounds show, as the canvas writes their paths, in the file's order.
    let filePaths: [String]

    static let empty = CanvasContents(textCards: [], filePaths: [])

    private init(textCards: [TextCard], filePaths: [String]) {
        self.textCards = textCards
        self.filePaths = filePaths
    }

    /// A canvas that doesn't read holds nothing to search or to link from.
    init(text: String, of canvas: VaultItem) {
        guard let file = try? CanvasFile(parsing: text) else {
            self = .empty
            return
        }
        var cards: [(node: CanvasNode, text: String)] = []
        var paths: [String] = []
        for node in file.nodes {
            switch node.content {
            case .text(let text): cards.append((node, text))
            case .file(let path, _): paths.append(path)
            case .group(_, let background?, _): paths.append(background)
            case .group, .link, .unknown: break
            }
        }
        // `sorted` alone may reorder cards at the same place, so their place in the file breaks ties.
        textCards = cards.enumerated()
            .sorted { ($0.element.node.y, $0.element.node.x, $0.offset) < ($1.element.node.y, $1.element.node.x, $1.offset) }
            .map { Self.card($0.element.node.id, text: $0.element.text, of: canvas) }
        filePaths = paths.filter { !$0.isEmpty }
    }

    private static func card(_ id: String, text: String, of canvas: VaultItem) -> TextCard {
        // A read with text always scans it. Links in a card's properties never count as backlinks.
        let (record, scan, metadata) = BaseRecord.read(canvas, text: text, size: 0, created: nil, modified: nil)
        return TextCard(id: id, scan: NoteScan(scan!, propertyLinks: []), properties: record.properties, tags: metadata!.tags)
    }
}
