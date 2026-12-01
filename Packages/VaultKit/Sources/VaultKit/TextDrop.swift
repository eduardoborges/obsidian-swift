import Foundation

/// Text dragged into a note goes in where it's dropped, as in Obsidian's editor. From another app, the drop takes the
/// drag's Markdown, its HTML as Markdown, a link to its web address or its plain text, chosen the way Obsidian reads a
/// drop. Text dragged within the note moves, and Option copies it. Dropped files go through `AttachmentImporter`.
public enum TextDrop {
    /// What a drop puts in the note.
    public enum Content: Equatable, Sendable {
        /// Markdown made from the drag: its own Markdown, its HTML converted or a link to its web address. It goes in
        /// like a paste, with the caret after it.
        case markdown(String)
        /// The drag's plain text, which goes in selected.
        case text(String)

        public var string: String {
            switch self {
            case .markdown(let markdown): markdown
            case .text(let text): text
            }
        }
    }

    /// What a drop puts in, or nil for nothing. `markdown` is the drag's Markdown, `html` its HTML (or its rich text as
    /// HTML) and `url` its web address. A copy from Obsidian, whose HTML carries a marker, goes in as plain text. HTML
    /// becomes Markdown while `convertsHTML` (Convert pasted HTML to Markdown) is on, and plain text otherwise. A web
    /// address becomes `[text](address)` when the plain text is something else, with a `!` for a picture, and goes in
    /// alone when there's no text. `asPlainText` (Shift held over the drop in Obsidian) takes the plain text whatever
    /// else the drag holds.
    public static func content(
        plainText: String?, markdown: String? = nil, html: String? = nil, url: String? = nil,
        convertsHTML: Bool, asPlainText: Bool = false
    ) -> Content? {
        let plainText = plainText ?? ""
        if !asPlainText, let converted = converted(plainText: plainText, markdown: markdown, html: html, url: url, convertsHTML: convertsHTML) {
            return .markdown(converted)
        }
        return plainText.isEmpty ? nil : .text(plainText)
    }

    /// Obsidian's reading of the drag, nil where it leaves the drop to the plain text.
    private static func converted(plainText: String, markdown: String?, html: String?, url: String?, convertsHTML: Bool) -> String? {
        if let html, html.contains("<!-- obsidian -->"), !plainText.isEmpty {
            return nil
        }
        if let markdown, !markdown.isEmpty {
            return markdown
        }
        if let html, !html.isEmpty {
            guard convertsHTML else { return nil }
            return HTMLToMarkdown.pasted(html, plainText: plainText, hasPicture: false)
        }
        if let url, !url.isEmpty {
            return link(to: url, text: plainText)
        }
        return nil
    }

    /// The extensions of pictures, which Obsidian links to with an embed.
    private static let pictureExtensions: Set<String> = ["bmp", "png", "jpg", "jpeg", "gif", "svg", "webp", "avif"]

    /// `[text](url)`, or `url` alone when there's no text. Nil when the text is the address itself, as it often is for
    /// a browser's link, so the address goes in as plain text.
    static func link(to url: String, text: String) -> String? {
        guard !text.isEmpty else { return url }
        let lowered = text.lowercased()
        guard url.lowercased() != lowered, url.lowercased().removingPercentEncoding != lowered else { return nil }
        // Obsidian takes the extension of everything after the last slash, query included.
        let name = url.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? url
        let dot = name.lastIndex(of: ".")
        let isPicture = dot.map { $0 != name.startIndex && name.index(after: $0) != name.endIndex
            && pictureExtensions.contains(name[name.index(after: $0)...].lowercased()) } ?? false
        return (isPicture ? "!" : "") + "[\(text)](\(url))"
    }

    /// A drop's edits, made as one change, and the range the dropped text takes afterwards.
    public struct Edit: Equatable, Sendable {
        /// In order, each in the text from before any of them.
        public let edits: [TextEdit]
        public let dropped: NSRange
    }

    /// The edits that put `text` at `location` in `string` and, for a move within the note, take `moved` out of where it
    /// was. Nil for a move onto the moved text or right next to it, which would change nothing. Under a table the text
    /// goes on a line of its own, as typing there does (see `AttachmentImporter.insertion`).
    /// - Parameter tables: The tables the editor draws as grids.
    public static func edit(
        inserting text: String, at location: Int, moving moved: [NSRange] = [], in string: NSString,
        tables: [LivePreview.TableSpan] = []
    ) -> Edit? {
        let moved = moved.filter { $0.length > 0 }.sorted { $0.location < $1.location }
        guard !text.isEmpty, location <= string.length,
              !moved.contains(where: { $0.location <= location && location <= NSMaxRange($0) }) else { return nil }
        let insertion = AttachmentImporter.insertion(of: text, at: NSRange(location: location, length: 0), in: string, tables: tables)
        let length = (text as NSString).length
        let end = (insertion.caret ?? location + length) - moved.filter { NSMaxRange($0) <= location }.reduce(0) { $0 + $1.length }
        let edits = (moved.map { TextEdit(range: $0, replacement: "") } + [insertion]).sorted { $0.range.location < $1.range.location }
        return Edit(edits: edits, dropped: NSRange(location: end - length, length: length))
    }
}
