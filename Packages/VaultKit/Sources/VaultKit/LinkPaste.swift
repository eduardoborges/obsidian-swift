import Foundation

/// Edit › Paste of a web address over selected text links the text to it, as in Notion.
public enum LinkPaste {
    /// The address, when `pasted` is a single web address and nothing else: one line, once trimmed, starting with
    /// `http://`, `https://` or `mailto:`. Spaces may appear after the host, as in a hand-typed path, but not inside
    /// it, so `https://site.com and more` doesn't count.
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
            case .frontmatter, .comment, .footnote: true
            default: false
            }
        }.map(\.range) + preview.math.map(\.range) + linksAndCode(in: text)
        guard !excluded.contains(where: { NSIntersectionRange($0, selection).length > 0 }) else { return nil }
        return "[\(label(selected))](\(destination(address)))"
    }

    /// Whether a paste over `selection` lands inside a link, an embed or code: the caret, or either end of the
    /// selection, falls within one. A selection that takes in a whole link isn't inside it.
    public static func isInsideLinkOrCode(_ selection: NSRange, in text: String) -> Bool {
        let ends = [selection.location, NSMaxRange(selection)]
        if linksAndCode(in: text).contains(where: { span in ends.contains { span.location < $0 && $0 < NSMaxRange(span) } }) {
            return true
        }
        // The parse leaves the end of a code block nobody has closed yet out of the block.
        let nsText = text as NSString
        return selection.location == nsText.length && AttachmentImporter.endsInOpenCode(nsText)
    }

    /// Markdown links and images, wikilinks, embeds, bare URLs and code, including images in a table, which the live
    /// preview's embeds leave out.
    static func linksAndCode(in text: String) -> [NSRange] {
        let note = ParsedNote(text, readsMath: true)
        let comments = note.comments()
        var collector = SpanCollector(text: text, map: note.map, comments: comments, math: note.math, footnotes: [])
        collector.visit(note.document)
        collector.addObsidianSyntax(InlineScanner.matches(in: text), comments: comments)
        let linksAndImages = collector.linkRanges.map { NSRange($0, in: text) }
        return linksAndImages + collector.spans.filter { $0.role == .link || $0.role == .code }.map(\.range)
    }

    /// The link's text, with brackets escaped unless they pair up and a trailing backslash doubled, so neither ends
    /// the text early.
    static func label(_ text: String) -> String {
        var label = pairsUp(text, "[", "]") ? text : escaping(["[", "]"], in: text)
        let trailingBackslashes = label.reversed().prefix { $0 == "\\" }.count
        if trailingBackslashes % 2 == 1 {
            label += "\\"
        }
        return label
    }

    /// The address as a link destination: wrapped in `<` and `>` when it contains spaces, and with parentheses
    /// escaped unless they pair up.
    static func destination(_ address: String) -> String {
        if address.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }) {
            return "<" + escaping(["<", ">"], in: address) + ">"
        }
        return pairsUp(address, "(", ")") ? address : escaping(["(", ")"], in: address)
    }

    /// Whether every `open` in `text` has a matching `close` after it, ignoring escaped ones.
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
