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
    /// touching a link, an embed, code, a formula, a comment, a footnote or the frontmatter. `analysis` is the editor's,
    /// caught up with `text`, or nil to analyze the whole note here.
    public static func link(pasting pasted: String, in text: String, selection: NSRange, analysis: LivePreviewTracker? = nil) -> String? {
        let nsText = text as NSString
        guard selection.length > 0, NSMaxRange(selection) <= nsText.length, let address = webAddress(in: pasted) else { return nil }
        let selected = nsText.substring(with: selection)
        guard !selected.contains(where: \.isNewline) else { return nil }
        let syntax = Syntax(around: selection, in: nsText, analysis: analysis)
        let excluded = syntax.preview.styles.filter { span in
            switch span.role {
            case .frontmatter, .comment, .footnote: true
            default: false
            }
        }.map(\.range) + syntax.preview.math.map(\.range) + syntax.linksAndCode
        guard !excluded.contains(where: { NSIntersectionRange($0, selection).length > 0 }) else { return nil }
        return "[\(label(selected))](\(destination(address)))"
    }

    /// Whether a paste over `selection` lands inside a link, an embed or code: the caret, or either end of the
    /// selection, falls within one. A selection that takes in a whole link isn't inside it. A caret right before an
    /// indented code block's code, or right after it, is inside the block too, since no fence sits there. So is one
    /// in an empty `[[]]`, `![[]]` or `` ` ` ``, as autopair leaves after typing `[[` or a backtick, which the parse
    /// doesn't count as a link or code. `analysis` is as for `link(pasting:in:selection:analysis:)`.
    public static func isInsideLinkOrCode(_ selection: NSRange, in text: String, analysis: LivePreviewTracker? = nil) -> Bool {
        let nsText = text as NSString
        return isInsideLinkOrCode(selection, in: nsText, syntax: Syntax(around: selection, in: nsText, analysis: analysis))
    }

    /// Whether HTML pasted over `selection` goes in as its plain text: inside a link, an embed or code, as
    /// `isInsideLinkOrCode(_:in:analysis:)` says, or in the properties, where Markdown like `[a](b)` or `**a**` isn't
    /// valid YAML. `analysis` is as for `link(pasting:in:selection:analysis:)`.
    public static func takesPlainText(_ selection: NSRange, in text: String, analysis: LivePreviewTracker? = nil) -> Bool {
        let nsText = text as NSString
        let syntax = Syntax(around: selection, in: nsText, analysis: analysis)
        let ends = [selection.location, NSMaxRange(selection)]
        if let frontmatter = syntax.frontmatter, ends.contains(where: { frontmatter.location < $0 && $0 < NSMaxRange(frontmatter) }) {
            return true
        }
        return isInsideLinkOrCode(selection, in: nsText, syntax: syntax)
    }

    private static func isInsideLinkOrCode(_ selection: NSRange, in nsText: NSString, syntax: Syntax) -> Bool {
        let ends = [selection.location, NSMaxRange(selection)]
        if syntax.linksAndCode.contains(where: { span in ends.contains { span.location < $0 && $0 < NSMaxRange(span) } }) {
            return true
        }
        if ends.contains(where: { isInsideEmptyLinkOrCode($0, in: nsText) }) {
            return true
        }
        if syntax.indentedCode.contains(where: { $0.location <= selection.location && selection.location <= NSMaxRange($0) }) {
            return true
        }
        // The parse leaves the end of a code block nobody has closed yet out of the block.
        return selection.location == nsText.length && AttachmentImporter.endsInOpenCode(nsText)
    }

    /// Whether `location` sits between `[[` and `]]` or between two backticks.
    private static func isInsideEmptyLinkOrCode(_ location: Int, in text: NSString) -> Bool {
        func characters(from start: Int, length: Int) -> String? {
            guard start >= 0, start + length <= text.length else { return nil }
            return text.substring(with: NSRange(location: start, length: length))
        }
        if characters(from: location - 2, length: 2) == "[[", characters(from: location, length: 2) == "]]" {
            return true
        }
        return characters(from: location - 1, length: 1) == "`" && characters(from: location, length: 1) == "`"
    }

    /// The analysis of the blocks around a selection, which is all a paste there looks at.
    private struct Syntax {
        let preview: LivePreview
        /// The properties, fences included.
        let frontmatter: NSRange?
        /// Markdown links and images, wikilinks, embeds, bare URLs and code.
        let linksAndCode: [NSRange]
        /// The code of each indented code block, up to the end of its last line.
        let indentedCode: [NSRange]

        init(around selection: NSRange, in text: NSString, analysis: LivePreviewTracker?) {
            let analysis = analysis ?? LivePreviewTracker(text)
            preview = analysis.preview(touching: [selection])
            frontmatter = preview.styles.first { $0.role == .frontmatter }?.range
            linksAndCode = preview.styles.filter { $0.role == .link || $0.role == .code }.map(\.range)
                + analysis.markdownLinks(touching: [selection])
                + (frontmatter.map { Self.links(inFrontmatter: $0, of: text) } ?? [])
            let codeBlocks = preview.blocks.filter { block in
                if case .codeBlock = block.kind { true } else { false }
            }.map(\.range)
            indentedCode = preview.styles.filter { span in
                span.role == .code && codeBlocks.contains { NSLocationInRange(span.range.location, $0) } && !Self.startsAtFence(span.range, in: text)
            }.map { Self.trimmingLineBreak($0.range, in: text) }
        }

        /// The wikilinks and web addresses in the properties, which the analysis doesn't style as links.
        private static func links(inFrontmatter frontmatter: NSRange, of text: NSString) -> [NSRange] {
            let yaml = text.substring(with: frontmatter)
            return InlineScanner.matches(in: yaml).compactMap { match -> NSRange? in
                switch match.kind {
                case .wikiLink: NSRange(match.range, in: yaml)
                case .url: BareURL.linkedRange(of: match, in: yaml, blocked: [], inTableRow: false).map { NSRange($0, in: yaml) }
                default: nil
                }
            }.map { NSRange(location: frontmatter.location + $0.location, length: $0.length) }
        }

        /// cmark starts a fenced block's range at its fence, and an indented block's at its code.
        private static func startsAtFence(_ code: NSRange, in text: NSString) -> Bool {
            let start = text.substring(with: NSRange(location: code.location, length: min(3, code.length)))
            return start == "```" || start == "~~~"
        }

        /// `range` without the line break it may end with.
        private static func trimmingLineBreak(_ range: NSRange, in text: NSString) -> NSRange {
            guard range.length > 0 else { return range }
            var contentsEnd = 0
            text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(range) - 1, length: 0))
            return NSRange(location: range.location, length: max(min(NSMaxRange(range), contentsEnd) - range.location, 0))
        }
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
