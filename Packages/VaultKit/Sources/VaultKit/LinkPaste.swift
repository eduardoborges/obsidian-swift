import Foundation

/// Edit › Paste of a web address over selected text links the text to it, as in Notion.
public enum LinkPaste {
    /// The address, when `pasted` is one web address and nothing else: a single line, once the blank space around it
    /// goes, that starts with `http://`, `https://` or `mailto:`. Blank space can follow the host, as in a path
    /// written by hand, but not sit in it, so `https://site.com and more` isn't one.
    public static func webAddress(in pasted: String) -> String? {
        let address = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.contains(where: \.isNewline) else { return nil }
        let lowercased = address.lowercased()
        guard let scheme = ["https://", "http://", "mailto:"].first(where: lowercased.hasPrefix) else { return nil }
        // The host, or a mailto link's address, runs to the first `/`, `?` or `#`.
        let host = address.dropFirst(scheme.count).prefix { !"/?#".contains($0) }
        guard !host.isEmpty, !host.contains(where: \.isWhitespace) else { return nil }
        return address
    }

    /// `[text](address)` to replace the selected text when `pasted` is a web address. Nil when Paste should behave
    /// as usual: nothing selected, a selection spanning lines, a paste that isn't a single web address, or a selection
    /// touching a link, an embed, code, a formula, a comment, a footnote or the frontmatter.
    public static func link(pasting pasted: String, in text: String, selection: NSRange) -> String? {
        let nsText = text as NSString
        guard selection.length > 0, NSMaxRange(selection) <= nsText.length, let address = webAddress(in: pasted) else { return nil }
        let selected = nsText.substring(with: selection)
        guard !selected.contains(where: \.isNewline) else { return nil }
        let preview = LivePreview.analyze(text)
        let excluded = preview.styles.filter { span in
            switch span.role {
            case .code, .link, .frontmatter, .comment, .footnote: true
            default: false
            }
        }.map(\.range) + preview.embeds.map(\.range) + preview.math.map(\.range)
        guard !excluded.contains(where: { NSIntersectionRange($0, selection).length > 0 }) else { return nil }
        return "[\(label(selected))](\(destination(address)))"
    }

    /// The link's text, with its brackets escaped unless they pair up, and a backslash at its end doubled, so neither
    /// ends the text early.
    static func label(_ text: String) -> String {
        var label = pairsUp(text, "[", "]") ? text : escaping(["[", "]"], in: text)
        let trailingBackslashes = label.reversed().prefix { $0 == "\\" }.count
        if trailingBackslashes % 2 == 1 {
            label += "\\"
        }
        return label
    }

    /// The address as a link's destination: between `<` and `>` when it holds blank space, and with its parentheses
    /// escaped unless they pair up.
    static func destination(_ address: String) -> String {
        if address.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }) {
            return "<" + escaping(["<", ">"], in: address) + ">"
        }
        return pairsUp(address, "(", ")") ? address : escaping(["(", ")"], in: address)
    }

    /// Whether every `open` in `text` has its `close` after it, leaving out the escaped ones.
    private static func pairsUp(_ text: String, _ open: Character, _ close: Character) -> Bool {
        var depth = 0
        var isEscaped = false
        for character in text {
            defer { isEscaped = character == "\\" && !isEscaped }
            guard !isEscaped else { continue }
            if character == open {
                depth += 1
            } else if character == close {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }

    /// `text` with a backslash before each of `characters` that doesn't have one yet.
    private static func escaping(_ characters: Set<Character>, in text: String) -> String {
        var result = ""
        var isEscaped = false
        for character in text {
            if characters.contains(character), !isEscaped {
                result.append("\\")
            }
            result.append(character)
            isEscaped = character == "\\" && !isEscaped
        }
        return result
    }
}
