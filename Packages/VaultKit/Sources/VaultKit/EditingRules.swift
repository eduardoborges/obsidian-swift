import Foundation

/// A change to the note's text, in UTF-16 offsets like `NSTextView`.
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    /// Where the caret goes afterwards. `nil` leaves the selection alone.
    public let caret: Int?

    public init(range: NSRange, replacement: String, caret: Int? = nil) {
        self.range = range
        self.replacement = replacement
        self.caret = caret
    }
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

    /// Backspace with the caret right after a line's whole marker, at the start of its text, turns the block into
    /// plain text, as in Notion: `## Título`, `- [ ] item`, `1. item` and `> item` become `item`. Only the innermost
    /// marker goes, so `> - item` becomes `> item`, a nested item keeps its indentation and a callout becomes a plain
    /// quote. Nil anywhere else, and in code or the frontmatter. Works from the line alone, without parsing the note.
    public static func deleteBackward(in text: String, at caret: Int) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        guard caret > line.location,
              let match = lineMarker.firstMatch(in: text, options: [.anchored], range: line),
              NSMaxRange(match.range) == caret,
              !isInsideFencedCode(nsText, at: line.location) else { return nil }

        let marker = [match.range(at: 2), match.range(at: 3)].first { $0.location != NSNotFound }
        let removed: NSRange
        if let marker {
            removed = NSRange(location: marker.location, length: caret - marker.location)
        } else {
            // The innermost `>` and the space after it.
            let quote = match.range(at: 1)
            let last = (nsText.substring(with: quote) as NSString).range(of: ">", options: .backwards)
            guard last.location != NSNotFound else { return nil }
            removed = NSRange(location: quote.location + last.location, length: NSMaxRange(quote) - quote.location - last.location)
        }
        return TextEdit(range: removed, replacement: "", caret: removed.location)
    }

    /// Checks or unchecks the task on the line that holds `location`, in a bulleted or numbered list. Any character
    /// in the box counts as done, as in Obsidian, so `[/]` and `[-]` uncheck to `[ ]`, and `[ ]` checks to `[x]`.
    public static func toggleTask(in text: String, at location: Int) -> TextEdit? {
        let nsText = text as NSString
        let line = contentRange(ofLineAt: location, in: nsText)
        guard let match = taskLine.firstMatch(in: text, range: line) else { return nil }

        let mark = match.range(at: 1)
        let isDone = nsText.substring(with: mark) != " "
        return TextEdit(range: mark, replacement: isDone ? " " : "x", caret: nil)
    }

    /// `toggleTask(in:at:)` for a zero-based line of `text`, as reading view knows its tasks by line.
    public static func toggleTask(in text: String, line: Int) -> TextEdit? {
        guard let start = location(ofLine: line, in: text as NSString) else { return nil }
        return toggleTask(in: text, at: start)
    }

    /// Where a zero-based line starts, or nil past the last line. Lines break at LF, CR and CRLF only, as cmark
    /// numbers them for reading view, so a U+2028 in a paragraph doesn't shift the tasks below it.
    static func location(ofLine line: Int, in text: NSString) -> Int? {
        guard line >= 0 else { return nil }
        var remaining = line
        var location = 0
        while remaining > 0 {
            guard location < text.length else { return nil }
            let character = text.character(at: location)
            location += 1
            guard character == 0x0A || character == 0x0D else { continue }
            if character == 0x0D, location < text.length, text.character(at: location) == 0x0A {
                location += 1
            }
            remaining -= 1
        }
        return location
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

    /// Tab and Shift-Tab over a selection nest or unnest every list item on the selected lines by one level, as one
    /// change. The items keep their nesting under each other, so only the first one needs an item above it to nest
    /// under, as `indent(in:at:outdent:)` asks of a single item. A line the selection only reaches the start of
    /// stays, and so do lines in code. Nil when no selected line is a list item, and no edits when the items can't
    /// move.
    public static func indentLines(in text: String, selection: NSRange, outdent: Bool) -> [TextEdit]? {
        let nsText = text as NSString
        var lines: [(range: NSRange, prefix: LinePrefix)] = []
        var location = selection.location
        var code = CodeLines(text: nsText, from: contentRange(ofLineAt: location, in: nsText).location)
        repeat {
            let line = contentRange(ofLineAt: location, in: nsText)
            let content = nsText.substring(with: line)
            if !code.contains(line.location), let prefix = LinePrefix(content), prefix.list != nil {
                lines.append((line, prefix))
            }
            code.pass(content)
            let next = NSMaxRange(nsText.lineRange(for: NSRange(location: line.location, length: 0)))
            guard next > line.location else { break }
            location = next
        } while location < NSMaxRange(selection)

        guard let first = lines.first else { return nil }
        if outdent {
            // Every item moves by as much as the shallowest one, so a 2-space list keeps its levels.
            let shallowest = lines.map(\.prefix).filter { $0.indentWidth > 0 }.min { $0.indentWidth < $1.indentWidth }
            let step = shallowest.map { $0.indentation.hasPrefix("\t") ? 4 : min($0.indentWidth, 4) } ?? 0
            return lines.compactMap { line in
                let indentation = line.prefix.indentation
                guard !indentation.isEmpty else { return nil }
                let removed = indentation.hasPrefix("\t") ? 1 : min(indentation.prefix { $0 == " " }.count, step)
                guard removed > 0 else { return nil }
                return TextEdit(range: NSRange(location: line.range.location + (line.prefix.quote as NSString).length, length: removed), replacement: "", caret: nil)
            }
        }
        guard first.range.location > 0 else { return [] }
        let previousLine = contentRange(ofLineAt: first.range.location - 1, in: nsText)
        guard let previous = LinePrefix(nsText.substring(with: previousLine)), previous.list != nil,
              previous.quote == first.prefix.quote, previous.indentWidth >= first.prefix.indentWidth else { return [] }
        return lines.map { line in
            TextEdit(range: NSRange(location: line.range.location + (line.prefix.quote as NSString).length, length: 0), replacement: "\t", caret: nil)
        }
    }

    public static func isListItem(in text: String, at location: Int) -> Bool {
        let nsText = text as NSString
        return LinePrefix(nsText.substring(with: contentRange(ofLineAt: location, in: nsText)))?.list != nil
    }

    /// Typing a space after `[]` at the start of a line makes a task, like Notion. After a bullet or a number, the
    /// item becomes a task.
    public static func shortcut(in text: String, at caret: Int, typing typed: String) -> TextEdit? {
        guard typed == " " else { return nil }
        let nsText = text as NSString
        let line = contentRange(ofLineAt: caret, in: nsText)
        let beforeCaret = nsText.substring(with: NSRange(location: line.location, length: caret - line.location))
        guard beforeCaret.hasSuffix("[]") else { return nil }
        let head = String(beforeCaret.dropLast(2))
        let brackets = NSRange(location: caret - 2, length: 2)

        if head.allSatisfy({ $0 == " " || $0 == "\t" }) {
            let start = line.location + (head as NSString).length
            return TextEdit(range: NSRange(location: start, length: caret - start), replacement: "- [ ] ", caret: start + 6)
        }
        guard let prefix = LinePrefix(head), prefix.length == (head as NSString).length else { return nil }
        let replacement: String
        switch prefix.list {
        case nil: replacement = "- [ ] "
        case .bullet(_, _, false), .ordered(_, _, _, false): replacement = "[ ] "
        default: return nil
        }
        return TextEdit(range: brackets, replacement: replacement, caret: brackets.location + (replacement as NSString).length)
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
    /// a line of text, and the properties would become text. Replacing the whole block is fine after Select All,
    /// which takes the whole note. Other selections that reach the folded block don't show it as selected, so typing
    /// over them would remove properties that don't look selected.
    public static func cutsIntoFrontmatter(_ range: NSRange, blockEnd: Int, afterSelectAll: Bool) -> Bool {
        range.location < blockEnd && !(afterSelectAll && range.location == 0 && NSMaxRange(range) >= blockEnd)
    }

    /// `selection` without the part that lies in the frontmatter block, when it runs from the block into the body.
    /// Shift-Up or a drag up from the body's first line reaches the top of the note, and the folded block would be
    /// selected without showing it. A selection inside the block or in the body stays as it is.
    public static func selectionOutsideFrontmatter(_ selection: NSRange, blockEnd: Int) -> NSRange {
        guard selection.location < blockEnd, NSMaxRange(selection) >= blockEnd else { return selection }
        return NSRange(location: blockEnd, length: NSMaxRange(selection) - blockEnd)
    }

    /// A line's markers: quote marks (group 1), then indentation and a list, task or heading marker (group 2, without
    /// the indentation), or a callout's type (group 3).
    private static let lineMarker = try! NSRegularExpression(
        pattern: "((?:[ \t]{0,3}>[ \t]?)*)(?:[ \t]*((?:[-*+]|\\d{1,9}[.)])[ \t]+(?:\(TaskBox.pattern)[ \t]+)?|#{1,6}[ \t]+)|(\\[![A-Za-z][\\w-]*\\][+-]?[ \t]*))?"
    )

    /// A task's line up to its box, in a quote or not, with the character in the box as group 1. An item can start on
    /// its parent's line, as in `- - [ ] task`.
    private static let taskLine = try! NSRegularExpression(
        pattern: "^[ \t]*(?:>[ \t]?)*[ \t]*(?:(?:[-*+]|\\d{1,9}[.)])[ \t]+)+\\[(\\X)\\](?:[ \t]|$)"
    )

    /// Counts the code fences above `lineStart`, which is much cheaper than parsing the note on every Enter.
    /// Text inside the frontmatter counts as code too.
    static func isInsideFencedCode(_ text: NSString, at lineStart: Int) -> Bool {
        CodeLines(text: text, from: lineStart).contains(lineStart)
    }

    /// Which lines are code, from the frontmatter and the code fences, read one line after another from a start
    /// line on.
    struct CodeLines {
        private let frontmatterEnd: Int
        private var openFence: String?

        /// Reads the fences above `lineStart`.
        init(text: NSString, from lineStart: Int) {
            frontmatterEnd = Frontmatter.find(in: text as String).map { NSRange($0.blockRange, in: text as String).upperBound } ?? 0
            var openFence: String?
            text.enumerateSubstrings(in: NSRange(location: 0, length: lineStart), options: [.byLines]) { line, _, _, _ in
                Self.pass(line ?? "", openFence: &openFence)
            }
            self.openFence = openFence
        }

        /// Whether the line that starts at `lineStart`, the next one to pass, is code.
        func contains(_ lineStart: Int) -> Bool {
            lineStart < frontmatterEnd || openFence != nil
        }

        mutating func pass(_ line: String) {
            Self.pass(line, openFence: &openFence)
        }

        private static func pass(_ line: String, openFence: inout String?) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for fence in ["```", "~~~"] where trimmed.hasPrefix(fence) {
                if openFence == nil {
                    openFence = fence
                } else if openFence == fence, trimmed.allSatisfy({ String($0) == String(fence.first!) }) {
                    openFence = nil
                }
            }
        }
    }

    /// The line that holds `location`, without its line break.
    static func contentRange(ofLineAt location: Int, in text: NSString) -> NSRange {
        var start = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: min(location, text.length), length: 0))
        return NSRange(location: start, length: contentsEnd - start)
    }
}

/// A task's box: `[ ]`, `[x]` or any other single character between brackets, which Obsidian counts as done.
enum TaskBox {
    /// The box, for a regular expression. A space, a tab or the end of the line has to follow it.
    static let pattern = "\\[\\X\\](?=[ \t]|$)"

    /// The character in the box that starts `text`, and the box's length with the spaces after it in UTF-16 units.
    /// Nil when `text` doesn't start with a box followed by a space or nothing.
    static func match(_ text: Substring) -> (status: Character, length: Int)? {
        var characters = text.makeIterator()
        guard characters.next() == "[", let status = characters.next(), status != "\n", characters.next() == "]" else { return nil }
        let rest = text.dropFirst(3)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        let spaces = rest.prefix { $0 == " " || $0 == "\t" }
        return (status, text.prefix(3).utf16.count + spaces.utf16.count)
    }
}

/// The block syntax at the start of a line: quote marks, then indentation and a list marker.
struct LinePrefix {
    enum List {
        case bullet(marker: String, spacing: String, hasCheckbox: Bool)
        case ordered(number: Int, delimiter: String, spacing: String, hasCheckbox: Bool)
    }

    let quote: String
    let indentation: String
    let list: List?
    /// UTF-16 length of the whole prefix.
    let length: Int

    init?(_ line: String) {
        let nsLine = line as NSString
        guard let match = Self.regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) else { return nil }

        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : nsLine.substring(with: range)
        }

        quote = group(1) ?? ""
        indentation = group(2) ?? ""
        if let marker = group(3), let spacing = group(4) {
            list = .bullet(marker: marker, spacing: spacing, hasCheckbox: group(5) != nil)
        } else if let number = group(6).flatMap(Int.init), let delimiter = group(7), let spacing = group(8) {
            list = .ordered(number: number, delimiter: delimiter, spacing: spacing, hasCheckbox: group(9) != nil)
        } else {
            list = nil
        }
        guard !quote.isEmpty || list != nil else { return nil }
        length = match.range.length
    }

    /// Groups: quote marks, indentation, then a bullet, its spacing and box, or a number, its delimiter, spacing and box.
    private static let regex = try! NSRegularExpression(
        pattern: "^((?:[ \t]{0,3}>[ \t]?)*)([ \t]*)(?:([-*+])([ \t]+)(\(TaskBox.pattern)[ \t]*)?|(\\d{1,9})([.)])([ \t]+)(\(TaskBox.pattern)[ \t]*)?)?"
    )

    /// Indentation in columns, with tabs at 4 like Obsidian.
    var indentWidth: Int {
        indentation.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// What the next line starts with: the same quote and indentation, the next marker, an empty checkbox.
    var continuation: String {
        switch list {
        case .bullet(let marker, let spacing, let hasCheckbox):
            quote + indentation + marker + spacing + (hasCheckbox ? "[ ] " : "")
        case .ordered(let number, let delimiter, let spacing, let hasCheckbox):
            quote + indentation + "\(number + 1)" + delimiter + spacing + (hasCheckbox ? "[ ] " : "")
        case nil:
            quote
        }
    }

    /// The prefix after ending the innermost structure: an empty list item keeps only its quote.
    var withoutInnermostMarker: String {
        list == nil ? "" : quote
    }
}
