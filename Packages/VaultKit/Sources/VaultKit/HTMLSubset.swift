import Foundation

/// A color from a `style` attribute: a CSS name, `#rgb`, `#rrggbb` (with or without alpha), or `rgb()` and `rgba()`.
public struct CSSColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    init?(css: String) {
        let value = css.trimmingCharacters(in: .whitespaces).lowercased()
        if value.hasPrefix("#") {
            self.init(hex: value.dropFirst())
        } else if let match = value.wholeMatch(of: /rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*(?:,\s*([\d.]+)\s*)?\)/) {
            guard let red = Double(match.output.1), let green = Double(match.output.2), let blue = Double(match.output.3) else { return nil }
            let opacity = match.output.4.flatMap { Double($0) } ?? 1
            self.init(red: min(red, 255) / 255, green: min(green, 255) / 255, blue: min(blue, 255) / 255, opacity: min(opacity, 1))
        } else if let hex = Self.names[value] {
            self.init(hex: Substring(hex))
        } else {
            return nil
        }
    }

    private init?(hex: Substring) {
        let digits = hex.count == 3 || hex.count == 4 ? hex.map { "\($0)\($0)" }.joined() : String(hex)
        guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        let shifted = digits.count == 8 ? value : value << 8 | 0xFF
        self.init(
            red: Double(shifted >> 24 & 0xFF) / 255, green: Double(shifted >> 16 & 0xFF) / 255,
            blue: Double(shifted >> 8 & 0xFF) / 255, opacity: Double(shifted & 0xFF) / 255
        )
    }

    /// The CSS color names.
    private static let names: [String: String] = [
        "aliceblue": "f0f8ff", "antiquewhite": "faebd7", "aqua": "00ffff", "aquamarine": "7fffd4", "azure": "f0ffff",
        "beige": "f5f5dc", "bisque": "ffe4c4", "black": "000000", "blanchedalmond": "ffebcd", "blue": "0000ff",
        "blueviolet": "8a2be2", "brown": "a52a2a", "burlywood": "deb887", "cadetblue": "5f9ea0", "chartreuse": "7fff00",
        "chocolate": "d2691e", "coral": "ff7f50", "cornflowerblue": "6495ed", "cornsilk": "fff8dc", "crimson": "dc143c",
        "cyan": "00ffff", "darkblue": "00008b", "darkcyan": "008b8b", "darkgoldenrod": "b8860b", "darkgray": "a9a9a9",
        "darkgreen": "006400", "darkgrey": "a9a9a9", "darkkhaki": "bdb76b", "darkmagenta": "8b008b",
        "darkolivegreen": "556b2f", "darkorange": "ff8c00", "darkorchid": "9932cc", "darkred": "8b0000",
        "darksalmon": "e9967a", "darkseagreen": "8fbc8f", "darkslateblue": "483d8b", "darkslategray": "2f4f4f",
        "darkslategrey": "2f4f4f", "darkturquoise": "00ced1", "darkviolet": "9400d3", "deeppink": "ff1493",
        "deepskyblue": "00bfff", "dimgray": "696969", "dimgrey": "696969", "dodgerblue": "1e90ff", "firebrick": "b22222",
        "floralwhite": "fffaf0", "forestgreen": "228b22", "fuchsia": "ff00ff", "gainsboro": "dcdcdc",
        "ghostwhite": "f8f8ff", "gold": "ffd700", "goldenrod": "daa520", "gray": "808080", "green": "008000",
        "greenyellow": "adff2f", "grey": "808080", "honeydew": "f0fff0", "hotpink": "ff69b4", "indianred": "cd5c5c",
        "indigo": "4b0082", "ivory": "fffff0", "khaki": "f0e68c", "lavender": "e6e6fa", "lavenderblush": "fff0f5",
        "lawngreen": "7cfc00", "lemonchiffon": "fffacd", "lightblue": "add8e6", "lightcoral": "f08080",
        "lightcyan": "e0ffff", "lightgoldenrodyellow": "fafad2", "lightgray": "d3d3d3", "lightgreen": "90ee90",
        "lightgrey": "d3d3d3", "lightpink": "ffb6c1", "lightsalmon": "ffa07a", "lightseagreen": "20b2aa",
        "lightskyblue": "87cefa", "lightslategray": "778899", "lightslategrey": "778899", "lightsteelblue": "b0c4de",
        "lightyellow": "ffffe0", "lime": "00ff00", "limegreen": "32cd32", "linen": "faf0e6", "magenta": "ff00ff",
        "maroon": "800000", "mediumaquamarine": "66cdaa", "mediumblue": "0000cd", "mediumorchid": "ba55d3",
        "mediumpurple": "9370db", "mediumseagreen": "3cb371", "mediumslateblue": "7b68ee",
        "mediumspringgreen": "00fa9a", "mediumturquoise": "48d1cc", "mediumvioletred": "c71585",
        "midnightblue": "191970", "mintcream": "f5fffa", "mistyrose": "ffe4e1", "moccasin": "ffe4b5",
        "navajowhite": "ffdead", "navy": "000080", "oldlace": "fdf5e6", "olive": "808000", "olivedrab": "6b8e23",
        "orange": "ffa500", "orangered": "ff4500", "orchid": "da70d6", "palegoldenrod": "eee8aa", "palegreen": "98fb98",
        "paleturquoise": "afeeee", "palevioletred": "db7093", "papayawhip": "ffefd5", "peachpuff": "ffdab9",
        "peru": "cd853f", "pink": "ffc0cb", "plum": "dda0dd", "powderblue": "b0e0e6", "purple": "800080",
        "rebeccapurple": "663399", "red": "ff0000", "rosybrown": "bc8f8f", "royalblue": "4169e1",
        "saddlebrown": "8b4513", "salmon": "fa8072", "sandybrown": "f4a460", "seagreen": "2e8b57", "seashell": "fff5ee",
        "sienna": "a0522d", "silver": "c0c0c0", "skyblue": "87ceeb", "slateblue": "6a5acd", "slategray": "708090",
        "slategrey": "708090", "snow": "fffafa", "springgreen": "00ff7f", "steelblue": "4682b4", "tan": "d2b48c",
        "teal": "008080", "thistle": "d8bfd8", "tomato": "ff6347", "turquoise": "40e0d0", "violet": "ee82ee",
        "wheat": "f5deb3", "white": "ffffff", "whitesmoke": "f5f5f5", "yellow": "ffff00", "yellowgreen": "9acd32",
    ]
}

/// The part of HTML reading view draws natively: `u`, `s`, `del`, `ins`, `mark`, `b`, `strong`, `i`, `em`, `code`,
/// `kbd`, `sub`, `sup`, `br`, `span` with a color or background color, `a` with an address, `img` from the vault or
/// https, `details` with its `summary` as a disclosure, and `div` and `p` as blocks. Nothing in it runs: scripts and
/// event attributes are never read. An HTML block with any other tag shows as written, and so does any other tag in
/// a line. Markdown inside an HTML block stays as written.
enum HTMLSubset {
    // MARK: Tags

    struct Tag: Equatable {
        let name: String
        let attributes: [String: String]
        let isEnd: Bool
    }

    enum Token: Equatable {
        /// With its entities decoded.
        case text(String)
        case tag(Tag)
        case comment
        /// A doctype, CDATA or processing instruction.
        case other
    }

    /// The tag `source` holds whole, as cmark hands over inline HTML.
    static func tag(_ source: String) -> Tag? {
        guard let match = source.wholeMatch(of: tagPattern) else { return nil }
        return tag(from: match.output)
    }

    static func tokens(in html: String) -> [Token] {
        var tokens: [Token] = []
        var text = ""
        var index = html.startIndex
        func flushText() {
            if !text.isEmpty { tokens.append(.text(HTMLMarkup.decodingEntities(text))) }
            text = ""
        }
        while index < html.endIndex {
            let rest = html[index...]
            if rest.hasPrefix("<!--") {
                flushText()
                tokens.append(.comment)
                index = rest.range(of: "-->")?.upperBound ?? html.endIndex
            } else if rest.hasPrefix("<!") || rest.hasPrefix("<?") {
                flushText()
                tokens.append(.other)
                index = rest.firstIndex(of: ">").map(html.index(after:)) ?? html.endIndex
            } else if rest.first == "<", let match = rest.prefixMatch(of: tagPattern) {
                flushText()
                tokens.append(.tag(tag(from: match.output)))
                index = match.range.upperBound
            } else {
                text.append(html[index])
                index = html.index(after: index)
            }
        }
        flushText()
        return tokens
    }

    private static func tag(from match: (Substring, slash: Substring?, name: Substring, attributes: Substring, Substring?)) -> Tag {
        var attributes: [String: String] = [:]
        for attribute in match.attributes.matches(of: attributePattern) {
            let value = attribute.output.double ?? attribute.output.single ?? attribute.output.bare ?? ""
            attributes[attribute.output.name.lowercased()] = HTMLMarkup.decodingEntities(String(value))
        }
        return Tag(name: match.name.lowercased(), attributes: attributes, isEnd: match.slash != nil)
    }

    nonisolated(unsafe) private static let tagPattern =
        /<(?<slash>\/)?(?<name>[A-Za-z][A-Za-z0-9-]*)(?<attributes>(?:\s+[^\s"'>\/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*)\s*(\/)?>/
    nonisolated(unsafe) private static let attributePattern =
        /(?<name>[^\s"'>\/=]+)(?:\s*=\s*(?:"(?<double>[^"]*)"|'(?<single>[^']*)'|(?<bare>[^\s"'=<>`]+)))?/

    // MARK: Inline tags

    /// What an open tag does to the text inside it.
    struct Decoration: Equatable {
        var style: InlineStyle = []
        var highlight: HighlightColor?
        var color: CSSColor?
        var background: CSSColor?
        var link: String?
        var isCode = false

        /// This decoration with `inner`'s on top, as for a tag inside another.
        func adding(_ inner: Decoration) -> Decoration {
            Decoration(
                style: style.union(inner.style), highlight: inner.highlight ?? highlight, color: inner.color ?? color,
                background: inner.background ?? background, link: inner.link ?? link, isCode: isCode || inner.isCode
            )
        }

        func applied(to run: InlineRun) -> InlineRun {
            var run = run
            run.style.formUnion(style)
            run.highlight = run.highlight ?? highlight
            run.color = run.color ?? color
            run.background = run.background ?? background
            if run.kind == .text, let link {
                run.kind = .link(destination: link)
            } else if run.kind == .text, isCode {
                run.kind = .code
            }
            return run
        }
    }

    /// The tags that style the text inside them, and what each does.
    static func decoration(for tag: Tag) -> Decoration? {
        switch tag.name {
        case "b", "strong": Decoration(style: .bold)
        case "i", "em": Decoration(style: .italic)
        case "s", "del": Decoration(style: .strikethrough)
        case "u", "ins": Decoration(style: .underline)
        case "sub": Decoration(style: .subscript)
        case "sup": Decoration(style: .superscript)
        case "kbd": Decoration(style: .keyboard)
        case "code": Decoration(isCode: true)
        case "mark": Decoration(highlight: .plain)
        case "span": spanDecoration(style: tag.attributes["style"])
        case "a": Decoration(link: tag.attributes["href"].flatMap(linkDestination))
        default: nil
        }
    }

    private static func spanDecoration(style: String?) -> Decoration {
        var decoration = Decoration()
        for declaration in (style ?? "").split(separator: ";") {
            let (property, value) = declaration.splitOnce(":")
            guard let value else { continue }
            switch property.trimmingCharacters(in: .whitespaces).lowercased() {
            case "color": decoration.color = CSSColor(css: String(value))
            case "background-color", "background": decoration.background = CSSColor(css: String(value))
            default: break
            }
        }
        return decoration
    }

    /// An address a link may go to: the web, mail, an `obsidian://` link, or a path in the vault. Never a script.
    static func linkDestination(_ href: String) -> String? {
        let href = href.trimmingCharacters(in: .whitespaces)
        guard !href.isEmpty else { return nil }
        guard let scheme = scheme(of: href) else { return href }
        return ["http", "https", "mailto", "obsidian"].contains(scheme) ? href : nil
    }

    /// An image from the vault, by its path, or from the web over https. An embed's size can't be a height alone,
    /// so an image with only a height keeps its own size.
    static func imageEmbed(for tag: Tag) -> Embed? {
        guard let source = tag.attributes["src"]?.trimmingCharacters(in: .whitespaces), !source.isEmpty else { return nil }
        if let scheme = scheme(of: source), scheme != "https" { return nil }
        let width = tag.attributes["width"].flatMap { Int($0) }
        let height = tag.attributes["height"].flatMap { Int($0) }
        let size = width.map { width in height.map { "\(width)x\($0)" } ?? String(width) } ?? ""
        let alt = tag.attributes["alt"] ?? ""
        return Embed(markdownDestination: source, alt: size.isEmpty ? alt : "\(alt)|\(size)")
    }

    private static func scheme(of address: String) -> String? {
        guard let colon = address.firstIndex(of: ":"),
              address[..<colon].wholeMatch(of: /[A-Za-z][A-Za-z0-9+.-]*/) != nil else { return nil }
        return address[..<colon].lowercased()
    }

    /// What a tag in a line of Markdown does.
    enum InlineEffect: Equatable {
        /// Styles the text up to the tag that closes it.
        case open(name: String, Decoration)
        case close(name: String)
        /// Stands for a line break or an image.
        case run(InlineRun)
        /// Isn't one reading view draws, so it shows as written.
        case shown
    }

    static func inlineEffect(of source: String) -> InlineEffect {
        guard let tag = tag(source) else { return .shown }
        switch tag.name {
        case "br":
            return .run(InlineRun(text: "\n", kind: .lineBreak))
        case "img":
            guard !tag.isEnd, let embed = imageEmbed(for: tag) else { return .shown }
            return .run(InlineRun(text: embed.displayText, kind: .embed(embed)))
        default:
            guard let decoration = decoration(for: tag) else { return .shown }
            return tag.isEnd ? .close(name: tag.name) : .open(name: tag.name, decoration)
        }
    }

    // MARK: Blocks

    /// An HTML block as reading view draws it, or `nil` when it holds a tag reading view doesn't draw.
    static func blocks(from html: String) -> [Block]? {
        let tokens = tokens(in: html)
        guard tokens.allSatisfy(isDrawable) else { return nil }
        var builder = Builder()
        for token in tokens {
            builder.add(token)
        }
        return builder.finish()
    }

    private static func isDrawable(_ token: Token) -> Bool {
        switch token {
        case .text, .comment: true
        case .other: false
        case .tag(let tag):
            switch tag.name {
            case "br", "div", "p", "details", "summary": true
            case "img": tag.isEnd || imageEmbed(for: tag) != nil
            default: decoration(for: tag) != nil
            }
        }
    }

    private struct Builder {
        enum Kind: Equatable {
            case root, division, summary
            case details(isOpen: Bool)
        }

        struct Container {
            let kind: Kind
            let name: String
            var blocks: [Block] = []
            var runs: [InlineRun] = []
            var summary: [InlineRun] = []
            /// The inline tags open inside it, each with what it does.
            var open: [(name: String, decoration: Decoration)] = []
        }

        var stack = [Container(kind: .root, name: "")]

        mutating func add(_ token: Token) {
            switch token {
            case .text(let text):
                appendText(text)
            case .comment, .other:
                break
            case .tag(let tag):
                add(tag)
            }
        }

        private mutating func add(_ tag: Tag) {
            switch tag.name {
            case "br":
                append(InlineRun(text: "\n", kind: .lineBreak))
            case "img":
                if !tag.isEnd, let embed = imageEmbed(for: tag) {
                    append(InlineRun(text: embed.displayText, kind: .embed(embed)))
                }
            case "div", "p", "details", "summary":
                if !tag.isEnd {
                    endParagraph()
                    let kind: Kind = switch tag.name {
                    case "details": .details(isOpen: tag.attributes["open"] != nil)
                    case "summary": .summary
                    default: .division
                    }
                    stack.append(Container(kind: kind, name: tag.name))
                } else if let index = stack.lastIndex(where: { $0.name == tag.name }), index > 0 {
                    while stack.count > index {
                        closeContainer()
                    }
                }
                // An end tag that nothing opened, as when a blank line splits an HTML block, shows nothing.
            default:
                guard let decoration = decoration(for: tag) else { return }
                let last = stack.count - 1
                if !tag.isEnd {
                    stack[last].open.append((tag.name, decoration))
                } else if let index = stack[last].open.lastIndex(where: { $0.name == tag.name }) {
                    stack[last].open.removeSubrange(index...)
                }
            }
        }

        /// Runs of blanks show as one space, as in a browser, and none at the start of a line.
        private mutating func appendText(_ text: String) {
            var shown = text.replacing(/[ \t\r\n]+/, with: " ")
            let runs = stack[stack.count - 1].runs
            if runs.isEmpty || runs.last?.kind == .lineBreak || runs.last?.text.hasSuffix(" ") == true {
                shown = String(shown.drop { $0 == " " })
            }
            guard !shown.isEmpty else { return }
            append(InlineRun(text: shown))
        }

        private mutating func append(_ run: InlineRun) {
            // Tags open in a block around this one still style its text.
            let decoration = stack.flatMap(\.open).reduce(Decoration()) { $0.adding($1.decoration) }
            let run = decoration.applied(to: run)
            let last = stack.count - 1
            if let previous = stack[last].runs.last, previous.kind == .text, run.kind == .text, previous.withText(run.text) == run {
                stack[last].runs[stack[last].runs.count - 1].text += run.text
            } else {
                stack[last].runs.append(run)
            }
        }

        /// The text so far becomes a paragraph, without a space at its end.
        private mutating func endParagraph() {
            let last = stack.count - 1
            var runs = stack[last].runs
            stack[last].runs = []
            if let final = runs.last, final.kind == .text {
                runs[runs.count - 1].text = final.text.trimmingSuffix { $0 == " " }
                if runs[runs.count - 1].text.isEmpty { runs.removeLast() }
            }
            if !runs.isEmpty {
                stack[last].blocks += ReadingModel.paragraphBlocks(runs)
            }
        }

        private mutating func closeContainer() {
            endParagraph()
            let container = stack.removeLast()
            let parent = stack.count - 1
            switch container.kind {
            case .root, .division:
                stack[parent].blocks += container.blocks
            case .summary:
                if case .details = stack[parent].kind {
                    stack[parent].summary = container.blocks.flatMap { block -> [InlineRun] in
                        if case .paragraph(let runs) = block { runs } else { [] }
                    }
                } else {
                    stack[parent].blocks += container.blocks
                }
            case .details(let isOpen):
                stack[parent].blocks.append(.details(summary: container.summary, blocks: container.blocks, isOpen: isOpen))
            }
        }

        mutating func finish() -> [Block] {
            while stack.count > 1 {
                closeContainer()
            }
            endParagraph()
            return stack[0].blocks
        }
    }
}

extension InlineRun {
    /// The run with other text and everything else the same.
    func withText(_ text: String) -> InlineRun {
        var run = self
        run.text = text
        return run
    }
}
