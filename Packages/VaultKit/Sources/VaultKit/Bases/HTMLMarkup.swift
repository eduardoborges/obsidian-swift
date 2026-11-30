import Foundation

/// `html()` output as runs of styled text, for a table to draw: bold (`b`, `strong`), italic (`i`, `em`), links
/// (`a`), line breaks (`br`), and spans whose style sets a color or a background, nested in any order. Other
/// tags show only their text, and blanks collapse to one space, as a browser shows them.
public struct HTMLMarkup: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public var text: String
        public var isBold = false
        public var isItalic = false
        /// Where an `<a>` around the text points. Only web and mail addresses, and `obsidian:` links, are kept.
        public var link: URL?
        /// Hex colors, like `#2e7d32`, from the innermost span that sets one.
        public var foreground: String?
        public var background: String?

        public init(text: String, isBold: Bool = false, isItalic: Bool = false, link: URL? = nil, foreground: String? = nil, background: String? = nil) {
            self.text = text
            self.isBold = isBold
            self.isItalic = isItalic
            self.link = link
            self.foreground = foreground
            self.background = background
        }

        fileprivate func hasSameStyle(as other: Run) -> Bool {
            (isBold, isItalic, link, foreground, background) == (other.isBold, other.isItalic, other.link, other.foreground, other.background)
        }
    }

    /// Adjacent runs never share a style.
    public let runs: [Run]

    public var plainText: String {
        runs.map(\.text).joined()
    }

    public init(_ html: String) {
        var runs: [Run] = []
        // The elements open around the text, each with the style it sets.
        var open: [(name: String, style: Run)] = [("", Run(text: ""))]

        func append(_ text: String) {
            guard !text.isEmpty else { return }
            var run = open.last!.style
            run.text = text
            if let last = runs.last, last.hasSameStyle(as: run) {
                runs[runs.count - 1].text += text
            } else {
                runs.append(run)
            }
        }

        var rest = html[...]
        while !rest.isEmpty {
            guard let tagStart = Self.tagStart(in: rest),
                  let tagEnd = rest[tagStart...].firstIndex(of: ">") else {
                append(Self.text(rest))
                break
            }
            append(Self.text(rest[..<tagStart]))
            let tag = Tag(rest[rest.index(after: tagStart)..<tagEnd])
            rest = rest[rest.index(after: tagEnd)...]

            if tag.isClosing {
                // Closes the element with its name, and any left open inside it.
                if let index = open.lastIndex(where: { $0.name == tag.name }), index > 0 {
                    open.removeSubrange(index...)
                }
            } else if tag.name == "br" {
                append("\n")
            } else if !tag.name.isEmpty, !Self.voidElements.contains(tag.name), !tag.closesItself {
                open.append((tag.name, tag.style(inside: open.last!.style)))
            }
        }

        // Blanks at either end don't show.
        if let first = runs.first?.text, first.first == " " {
            runs[0].text.removeFirst()
        }
        if let last = runs.last?.text, last.last == " " {
            runs[runs.count - 1].text.removeLast()
        }
        self.runs = runs.filter { !$0.text.isEmpty }
    }

    /// Where the next tag starts. A `<` that isn't followed by a letter, `/` or `!`, as in `1 < 2`, is text.
    private static func tagStart(in text: Substring) -> Substring.Index? {
        var index = text.startIndex
        while let start = text[index...].firstIndex(of: "<") {
            let next = text.index(after: start)
            if next < text.endIndex, text[next].isLetter || text[next] == "/" || text[next] == "!" { return start }
            index = next
        }
        return nil
    }

    /// Tags that never hold text, so they have no closing tag to wait for.
    private static let voidElements: Set<String> = ["img", "hr", "input", "meta", "link", "wbr", "col", "source"]

    /// Text between tags, with its blanks collapsed and its entities read.
    private static func text(_ raw: Substring) -> String {
        decodingEntities(String(raw.replacing(/\s+/, with: " ")))
    }

    /// `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`, `&apos;`, `&nbsp;` and numeric entities like `&#8212;` or `&#x2014;`.
    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        return text.replacing(/&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z]+);/) { match in
            let name = String(match.output.1)
            if let character = named[name] { return character }
            let number = name.hasPrefix("#x") || name.hasPrefix("#X") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
            guard name.hasPrefix("#"), let number, let scalar = Unicode.Scalar(number) else { return String(match.output.0) }
            return String(Character(scalar))
        }
    }

    /// One tag, like `span style="color:#fff"`, `/b` or `br/`.
    private struct Tag {
        let name: String
        let isClosing: Bool
        let closesItself: Bool
        let attributes: [String: String]

        init(_ source: Substring) {
            var body = source.trimmingCharacters(in: .whitespaces)[...]
            isClosing = body.hasPrefix("/")
            if isClosing { body = body.dropFirst() }
            // `<br/>`, `<br />` and `<span style="x"/>` close themselves. In `<a href=https://a.com/>` the slash
            // belongs to the address.
            let beforeSlash = body.dropLast()
            let isBareName = beforeSlash.allSatisfy { $0.isLetter || $0.isNumber }
            let endsAttribute = beforeSlash.last.map { $0.isWhitespace || $0 == "\"" || $0 == "'" } ?? false
            closesItself = body.hasSuffix("/") && (isBareName || endsAttribute)
            if closesItself { body = body.dropLast() }
            name = String(body.prefix { $0.isLetter || $0.isNumber }).lowercased()
            var attributes: [String: String] = [:]
            for match in body.dropFirst(name.count).matches(of: Self.attribute) {
                let value = match.output.2 ?? match.output.3 ?? match.output.4 ?? ""
                attributes[match.output.1.lowercased()] = HTMLMarkup.decodingEntities(String(value))
            }
            self.attributes = attributes
        }

        /// The style of text inside this element, which sits inside text styled as `outer`.
        func style(inside outer: Run) -> Run {
            var style = outer
            switch name {
            case "b", "strong": style.isBold = true
            case "i", "em": style.isItalic = true
            case "a":
                if let href = attributes["href"], let url = URL(string: href), let scheme = url.scheme?.lowercased(),
                   ["http", "https", "mailto", "obsidian"].contains(scheme) {
                    style.link = url
                }
            default: break
            }
            for declaration in (attributes["style"] ?? "").split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                guard parts.count == 2, HTMLLabel.rgb(parts[1]) != nil else { continue }
                switch parts[0] {
                case "color": style.foreground = parts[1]
                case "background", "background-color": style.background = parts[1]
                default: break
                }
            }
            return style
        }

        nonisolated(unsafe) private static let attribute = /([A-Za-z][\w:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/
    }
}
