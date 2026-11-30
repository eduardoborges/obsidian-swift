import Foundation

/// A change to the note's text, in UTF-16 offsets like `NSTextView`.
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    /// Where the caret goes afterwards. `nil` leaves the selection alone.
    public let caret: Int?
}

/// Notion-style editing on top of plain Markdown. Each rule returns the Markdown edit to make,
/// or `nil` to let the text view do its default thing.
public enum EditingRules {
    /// Enter continues a list, task list or quote. On an item with no text it ends the list instead.
    public static func newline(in text: String, at caret: Int) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        guard let prefix = LinePrefix(nsText.substring(with: line)),
              caret >= line.location + prefix.length,
              !isInsideFencedCode(nsText, at: line.location) else { return nil }

        let content = nsText.substring(with: NSRange(location: line.location + prefix.length, length: line.length - prefix.length))
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            return TextEdit(range: NSRange(location: line.location, length: line.length), replacement: prefix.withoutInnermostMarker, caret: line.location + (prefix.withoutInnermostMarker as NSString).length)
        }

        let insertion = "\n" + prefix.continuation
        return TextEdit(range: NSRange(location: caret, length: 0), replacement: insertion, caret: caret + (insertion as NSString).length)
    }

    /// Backspace right after a hidden marker removes the innermost one: `> - item` becomes `> item`,
    /// then `item`. Ordered list numbers stay visible in the editor, so Backspace edits them as text.
    /// Works from the line alone, without parsing the note, since it runs on every Backspace.
    public static func deleteBackward(in text: String, at caret: Int) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        let beforeCaret = NSRange(location: line.location, length: caret - line.location)
        guard beforeCaret.length > 0,
              let match = markerOnly.firstMatch(in: text, options: [.anchored], range: beforeCaret),
              match.range == beforeCaret,
              !isInsideFencedCode(nsText, at: line.location) else { return nil }

        let quote = match.range(at: 1)
        let marker = NSRange(location: NSMaxRange(quote), length: caret - NSMaxRange(quote))
        let removed = marker.length > 0 ? marker : quote
        let isOrdered = nsText.substring(with: marker).trimmingCharacters(in: .whitespaces).first?.isNumber == true
        guard removed.length > 0, !isOrdered else { return nil }
        return TextEdit(range: removed, replacement: "", caret: removed.location)
    }

    /// Checks or unchecks the task on the line that holds `location`.
    public static func toggleTask(in text: String, at location: Int) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: location, in: nsText)
        guard let regex = try? NSRegularExpression(pattern: "^[ \t]*(?:>[ \t]?)*[ \t]*[-*+][ \t]+\\[([ xX])\\]"),
              let match = regex.firstMatch(in: text, range: line) else { return nil }

        let mark = match.range(at: 1)
        let isDone = nsText.substring(with: mark) != " "
        return TextEdit(range: mark, replacement: isDone ? " " : "x", caret: nil)
    }

    /// Tab and Shift-Tab on a list item nest it one level deeper or shallower.
    /// Like Notion, an item only nests under the item right above it, so the first item can't move.
    /// Markdown agrees: an indented line with no item above it is a code block.
    public static func indent(in text: String, at caret: Int, outdent: Bool) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        guard let prefix = LinePrefix(nsText.substring(with: line)), prefix.list != nil else { return nil }

        let insertAt = line.location + (prefix.quote as NSString).length
        if !outdent {
            guard line.location > 0 else { return nil }
            let previousLine = contentRange(ofLineAt: line.location - 1, in: nsText)
            guard let previous = LinePrefix(nsText.substring(with: previousLine)), previous.list != nil,
                  previous.quote == prefix.quote,
                  previous.indentWidth >= prefix.indentWidth else { return nil }
            return TextEdit(range: NSRange(location: insertAt, length: 0), replacement: "\t", caret: caret + 1)
        }
        let indentation = prefix.indentation as NSString
        guard indentation.length > 0 else { return nil }
        let removed = indentation.hasPrefix("\t") ? 1 : min(indentation.length, 4)
        return TextEdit(range: NSRange(location: insertAt, length: removed), replacement: "", caret: max(caret - removed, insertAt))
    }

    public static func isListItem(in text: String, at location: Int) -> Bool {
        let nsText = text as NSString
        return LinePrefix(nsText.substring(with: contentRange(ofLineAt: location, in: nsText)))?.list != nil
    }

    /// Typing a space after `[]` at the start of a line makes a task, like Notion.
    public static func shortcut(in text: String, at caret: Int, typing typed: String) -> TextEdit? {
        guard typed == " " else { return nil }
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        let beforeCaret = nsText.substring(with: NSRange(location: line.location, length: caret - line.location))
        let indentation = beforeCaret.prefix { $0 == " " || $0 == "\t" }
        guard beforeCaret.dropFirst(indentation.count) == "[]" else { return nil }

        let start = line.location + (String(indentation) as NSString).length
        return TextEdit(range: NSRange(location: start, length: caret - start), replacement: "- [ ] ", caret: start + 6)
    }

    /// Typing the third `-` of `---` at the very beginning of a note, on a line of its own, starts its properties, as
    /// Obsidian's help describes: the dashes go, and the editor opens a new property in the panel instead. The note
    /// gets its frontmatter once the property has a name. An empty note is left empty, and text below stays.
    public static func startsProperties(in text: String, at caret: Int, typing typed: String) -> TextEdit? {
        let nsText = text as NSString
        guard typed == "-", caret == 2, nsText.length >= 2, nsText.substring(to: 2) == "--" else { return nil }
        let rest = nsText.substring(from: 2)
        if rest.allSatisfy(\.isWhitespace) {
            return TextEdit(range: NSRange(location: 0, length: nsText.length), replacement: "", caret: 0)
        }
        guard rest.first?.isLineBreak == true else { return nil }
        return TextEdit(range: NSRange(location: 0, length: 2), replacement: "", caret: 0)
    }

    /// Whether a change to `range` cuts into the frontmatter block that ends at `blockEnd`, the closing fence's line
    /// break included. Deleting back from the body, or typing in front of the opening fence, would join a fence to
    /// a line of text, and the properties would become text. Replacing the whole block, as Select All does, is fine.
    public static func cutsIntoFrontmatter(_ range: NSRange, blockEnd: Int) -> Bool {
        range.location < blockEnd && !(range.location == 0 && NSMaxRange(range) >= blockEnd)
    }

    /// Quote marks (group 1), then at most one list, task, heading or callout marker, and nothing else.
    private static let markerOnly = try! NSRegularExpression(
        pattern: "((?:[ \t]{0,3}>[ \t]?)*)(?:[ \t]*(?:[-*+][ \t]+(?:\\[[ xX]\\][ \t]+)?|\\d{1,9}[.)][ \t]+|#{1,6}[ \t]+)|\\[![A-Za-z][\\w-]*\\][+-]?[ \t]*)?"
    )

    /// Counts the code fences above `lineStart`, which is much cheaper than parsing the note on every Enter.
    /// Text inside the frontmatter counts as code too.
    static func isInsideFencedCode(_ text: NSString, at lineStart: Int) -> Bool {
        if let frontmatter = Frontmatter.find(in: text as String),
           lineStart < NSRange(frontmatter.blockRange, in: text as String).upperBound {
            return true
        }
        var openFence: String?
        text.enumerateSubstrings(in: NSRange(location: 0, length: lineStart), options: [.byLines]) { line, _, _, _ in
            let trimmed = (line ?? "").trimmingCharacters(in: .whitespaces)
            for fence in ["```", "~~~"] where trimmed.hasPrefix(fence) {
                if openFence == nil {
                    openFence = fence
                } else if openFence == fence, trimmed.allSatisfy({ String($0) == String(fence.first!) }) {
                    openFence = nil
                }
            }
        }
        return openFence != nil
    }

    /// The line that holds `location`, without its line break.
    static func contentRange(ofLineAt location: Int, in text: NSString) -> NSRange {
        var start = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: min(location, text.length), length: 0))
        return NSRange(location: start, length: contentsEnd - start)
    }
}

/// The block syntax at the start of a line: quote marks, then indentation and a list marker.
struct LinePrefix {
    enum List {
        case bullet(marker: String, spacing: String, hasCheckbox: Bool)
        case ordered(number: Int, delimiter: String, spacing: String)
    }

    let quote: String
    let indentation: String
    let list: List?
    /// UTF-16 length of the whole prefix.
    let length: Int

    init?(_ line: String) {
        let nsLine = line as NSString
        let pattern = "^((?:[ \t]{0,3}>[ \t]?)*)([ \t]*)(?:([-*+])([ \t]+)(\\[[ xX]\\][ \t]+)?|(\\d{1,9})([.)])([ \t]+))?"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) else { return nil }

        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : nsLine.substring(with: range)
        }

        quote = group(1) ?? ""
        indentation = group(2) ?? ""
        if let marker = group(3), let spacing = group(4) {
            list = .bullet(marker: marker, spacing: spacing, hasCheckbox: group(5) != nil)
        } else if let number = group(6).flatMap(Int.init), let delimiter = group(7), let spacing = group(8) {
            list = .ordered(number: number, delimiter: delimiter, spacing: spacing)
        } else {
            list = nil
        }
        guard !quote.isEmpty || list != nil else { return nil }
        length = match.range.length
    }

    /// Indentation in columns, with tabs at 4 like Obsidian.
    var indentWidth: Int {
        indentation.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// What the next line starts with: the same quote and indentation, the next marker, an empty checkbox.
    var continuation: String {
        switch list {
        case .bullet(let marker, let spacing, let hasCheckbox):
            quote + indentation + marker + spacing + (hasCheckbox ? "[ ] " : "")
        case .ordered(let number, let delimiter, let spacing):
            quote + indentation + "\(number + 1)" + delimiter + spacing
        case nil:
            quote
        }
    }

    /// The prefix after ending the innermost structure: an empty list item keeps only its quote.
    var withoutInnermostMarker: String {
        list == nil ? "" : quote
    }
}
