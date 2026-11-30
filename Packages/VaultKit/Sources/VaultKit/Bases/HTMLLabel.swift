import Foundation

/// How a table shows `html()` output. Bases made in Obsidian use it to draw colored labels, so a single
/// `<span>` around everything, whose style sets a background color, becomes a label in those colors. The
/// markup inside it, or all of it otherwise, shows as styled text: see `HTMLMarkup`.
public struct HTMLLabel: Equatable, Sendable {
    public let text: String
    /// Hex colors from the span's style, like `#2e7d32`.
    public let background: String?
    public let foreground: String?
    /// The markup inside the label's span, or all of it when there's no label.
    public let markup: HTMLMarkup

    public init(_ html: String) {
        let whole = NSRange(html.startIndex..., in: html)
        guard let match = Self.span.firstMatch(in: html, range: whole),
              let styleRange = Range(match.range(at: 2), in: html),
              let contentRange = Range(match.range(at: 3), in: html),
              Self.spansBalance(in: html[contentRange]) else {
            self.init(text: Self.plainText(html), background: nil, foreground: nil, markup: HTMLMarkup(html))
            return
        }

        var colors: [String: String] = [:]
        for declaration in html[styleRange].split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if parts.count == 2, Self.rgb(parts[1]) != nil {
                colors[parts[0]] = parts[1]
            }
        }
        let background = colors["background"] ?? colors["background-color"]
        let content = String(html[contentRange])
        self.init(
            text: Self.plainText(content),
            background: background,
            foreground: colors["color"],
            // Without a background there's no label to draw, so the span's color stays on its text.
            markup: HTMLMarkup(background == nil ? html : content)
        )
    }

    private init(text: String, background: String?, foreground: String?, markup: HTMLMarkup) {
        self.text = text
        self.background = background
        self.foreground = foreground
        self.markup = markup
    }

    /// Whether every span opened in `content` closes inside it, so the outer span wraps the whole markup
    /// rather than ending early, as in `<span>a</span> <span>b</span>`.
    private static func spansBalance(in content: Substring) -> Bool {
        var depth = 0
        for match in content.matches(of: /(?i)<(\/?)span\b/) {
            depth += match.output.1.isEmpty ? 1 : -1
            if depth < 0 { return false }
        }
        return depth == 0
    }

    /// `#rgb` or `#rrggbb` as red, green and blue from 0 to 1.
    public static func rgb(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        guard hex.hasPrefix("#") else { return nil }
        var digits = String(hex.dropFirst())
        if digits.count == 3 {
            digits = digits.map { "\($0)\($0)" }.joined()
        }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// The markup without its tags, and with the common entities turned back into characters.
    public static func plainText(_ html: String) -> String {
        let withoutTags = html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&amp;": "&"]
        return entities.reduce(withoutTags) { text, entity in text.replacingOccurrences(of: entity.key, with: entity.value) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let span = try! NSRegularExpression(
        pattern: #"^\s*<span\s+style\s*=\s*(['"])(.*?)\1\s*>(.*)</span>\s*$"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
}
