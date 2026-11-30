import Foundation

/// What a link card shows about a web page before it loads: its title and its icon, read from the page's HTML.
public struct WebPageMetadata: Equatable, Sendable {
    /// The page's `<title>`, or its `og:title` when it has none. `nil` when it names neither.
    public var title: String?
    /// The icon a `<link rel="icon">` names, or `/favicon.ico` on the page's site, where browsers look when a
    /// page names none. `nil` for an address that isn't on the web.
    public var iconURL: URL?

    public init(title: String? = nil, iconURL: URL? = nil) {
        self.title = title
        self.iconURL = iconURL
    }

    /// Reads the page at `url`, which relative icon paths start from. Only the start of the page matters, so
    /// a caller can pass the first part of a large one.
    public init(html: String, url: URL) {
        // The title and icons sit in the head, and the body can hold other pages' titles, as in an embedded tweet.
        let head = html.range(of: "</head>", options: .caseInsensitive).map { html[..<$0.lowerBound] } ?? html[...]

        var title: String?
        if let match = head.firstMatch(of: /(?is)<title\b[^>]*>(.*?)<\/title>/) {
            title = Self.text(String(match.output.1))
        }

        var ogTitle: String?
        var icon: URL?
        var touchIcon: URL?
        for tag in head.matches(of: /(?i)<(meta|link)\b([^>]*)>/) {
            let attributes = Self.attributes(String(tag.output.2))
            if tag.output.1.lowercased() == "meta" {
                if ogTitle == nil, attributes["property"]?.lowercased() == "og:title" || attributes["name"]?.lowercased() == "og:title" {
                    ogTitle = attributes["content"].flatMap(Self.text)
                }
                continue
            }
            let relations = Set((attributes["rel"] ?? "").lowercased().split(whereSeparator: \.isWhitespace))
            guard let href = attributes["href"], let resolved = URL(string: href, relativeTo: url)?.absoluteURL else { continue }
            if icon == nil, relations.contains("icon") {
                icon = resolved
            } else if touchIcon == nil, relations.contains("apple-touch-icon") {
                touchIcon = resolved
            }
        }

        self.title = title ?? ogTitle
        let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        iconURL = icon ?? touchIcon ?? (isWeb ? URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL : nil)
    }

    /// The attributes of a tag, by lowercased name, with entities decoded.
    private static func attributes(_ text: String) -> [String: String] {
        var attributes: [String: String] = [:]
        for match in text.matches(of: /([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/) {
            let value = match.output.2 ?? match.output.3 ?? match.output.4 ?? ""
            let name = match.output.1.lowercased()
            if attributes[name] == nil {
                attributes[name] = decodingEntities(String(value))
            }
        }
        return attributes
    }

    /// Text with its entities decoded and its runs of white space made single spaces. `nil` when blank.
    private static func text(_ html: String) -> String? {
        let text = decodingEntities(html)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// Decodes `&amp;`, `&#39;`, `&#x27;` and the other entities titles use most.
    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
            "ndash": "–", "mdash": "—", "hellip": "…", "laquo": "«", "raquo": "»", "copy": "©", "reg": "®",
            "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "middot": "·", "bull": "•",
        ]
        return text.replacing(/&(#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z]+);/) { match in
            let entity = String(match.output.1)
            if entity.hasPrefix("#") {
                let digits = entity.dropFirst()
                let value = digits.first.map { "xX".contains($0) } == true
                    ? UInt32(digits.dropFirst(), radix: 16)
                    : UInt32(digits)
                return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
            }
            return named[entity.lowercased()] ?? String(match.output.0)
        }
    }
}
