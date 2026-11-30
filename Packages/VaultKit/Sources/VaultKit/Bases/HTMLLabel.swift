import Foundation

/// How a table shows `html()` output. Bases made in Obsidian use it to draw colored labels, so a single
/// `<span>` whose style sets a background color becomes a label in those colors. Any other markup
/// shows as its text.
public struct HTMLLabel: Equatable, Sendable {
    public let text: String
    /// Hex colors from the span's style, like `#2e7d32`.
    public let background: String?
    public let foreground: String?

    public init(_ html: String) {
        let whole = NSRange(html.startIndex..., in: html)
        guard let match = Self.span.firstMatch(in: html, range: whole),
              let styleRange = Range(match.range(at: 2), in: html),
              let contentRange = Range(match.range(at: 3), in: html) else {
            self.init(text: Self.plainText(html), background: nil, foreground: nil)
            return
        }

        var colors: [String: String] = [:]
        for declaration in html[styleRange].split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if parts.count == 2, Self.rgb(parts[1]) != nil {
                colors[parts[0]] = parts[1]
            }
        }
        self.init(
            text: Self.plainText(String(html[contentRange])),
            background: colors["background"] ?? colors["background-color"],
            foreground: colors["color"]
        )
    }

    private init(text: String, background: String?, foreground: String?) {
        self.text = text
        self.background = background
        self.foreground = foreground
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
