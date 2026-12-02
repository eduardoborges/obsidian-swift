import Foundation

/// A block or an insert the editor's `/` menu offers, as Notion's does.
public enum SlashCommand: String, CaseIterable, Sendable {
    case heading1, heading2, heading3
    case todoList, bulletedList, numberedList
    case quote, callout, codeBlock, mathBlock, table, divider
    case linkToNote, embed
    case insertTemplate, insertCurrentDate, insertCurrentTime

    public var title: String {
        switch self {
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .todoList: "To-do list"
        case .bulletedList: "Bulleted list"
        case .numberedList: "Numbered list"
        case .quote: "Quote"
        case .callout: "Callout"
        case .codeBlock: "Code block"
        case .mathBlock: "Math block"
        case .table: "Table"
        case .divider: "Divider"
        case .linkToNote: "Link to note"
        case .embed: "Embed"
        case .insertTemplate: "Insert template"
        case .insertCurrentDate: "Insert current date"
        case .insertCurrentTime: "Insert current time"
        }
    }

    /// The Markdown it writes, which the menu shows under the title.
    public var markdown: String {
        switch self {
        case .heading1: "# Heading"
        case .heading2: "## Heading"
        case .heading3: "### Heading"
        case .todoList: "- [ ] Task"
        case .bulletedList: "- Item"
        case .numberedList: "1. Item"
        case .quote: "> Quote"
        case .callout: "> [!note]"
        case .codeBlock: "``` code ```"
        case .mathBlock: "$$ formula $$"
        case .table: "| Table |"
        case .divider: "---"
        case .linkToNote: "[[Note]]"
        case .embed: "![[File]]"
        case .insertTemplate: "From the templates folder"
        case .insertCurrentDate: "In the Templates date format"
        case .insertCurrentTime: "In the Templates time format"
        }
    }

    /// Other words that find it, as `hr` finds Divider.
    var keywords: [String] {
        switch self {
        case .heading1: ["h1", "title"]
        case .heading2: ["h2", "subtitle"]
        case .heading3: ["h3"]
        case .todoList: ["todo", "task", "checkbox", "checklist"]
        case .bulletedList: ["ul", "bullet", "unordered"]
        case .numberedList: ["ol", "ordered", "1."]
        case .quote: ["blockquote"]
        case .callout: ["admonition"]
        case .codeBlock: ["```", "snippet"]
        case .mathBlock: ["latex", "tex", "equation", "formula", "$$"]
        case .table: ["grid"]
        case .divider: ["hr", "rule", "line", "separator", "---"]
        case .linkToNote: ["wikilink", "internal link"]
        case .embed: ["transclusion", "image", "attachment"]
        case .insertTemplate: ["template"]
        case .insertCurrentDate: ["today"]
        case .insertCurrentTime: ["now", "clock"]
        }
    }

    /// From the Templates core plugin.
    public var needsTemplates: Bool {
        switch self {
        case .insertTemplate, .insertCurrentDate, .insertCurrentTime: true
        default: false
        }
    }

    /// What the menu lists, in its order. `templates` adds the Templates plugin's commands, and `insertsTemplates`
    /// keeps Insert template among them, which needs a note open in the editor.
    public static func available(templates: Bool, insertsTemplates: Bool) -> [SlashCommand] {
        allCases.filter { command in
            !command.needsTemplates || (templates && (command != .insertTemplate || insertsTemplates))
        }
    }
}

/// A command the menu lists for what's typed after the `/`.
public struct SlashCommandMatch: Equatable, Sendable {
    public let command: SlashCommand
    /// The characters of the title that matched, as offsets in `Character`s.
    public let highlights: [Int]
}

/// What a pick does to the note.
public struct SlashEdit: Equatable, Sendable {
    /// One edit, so the pick is one step for Undo.
    public let change: TextChange
    /// Where a table the pick added starts, so the editor can start editing its first cell.
    public let table: Int?
}

/// The rules of the editor's `/` menu: where a `/` opens it, what it lists for what's typed after it, and what a pick
/// writes.
public enum SlashMenu {
    /// Whether the `/` at `slash` opens the menu. It has to start the line or follow a space or tab, so `1/2`, a word
    /// with a slash and the slashes of `https://` don't. It doesn't open in a code block or the frontmatter, which
    /// `isInCode` tells from a UTF-16 location, in inline code, on a table row or in a link being typed.
    public static func opens(at slash: Int, in text: String, isInCode: (Int) -> Bool) -> Bool {
        let nsText = text as NSString
        guard slash >= 0, slash < nsText.length, nsText.character(at: slash) == Code.slash else { return false }
        var lineStart = 0
        var lineEnd = 0
        nsText.getLineStart(&lineStart, end: nil, contentsEnd: &lineEnd, for: NSRange(location: slash, length: 0))
        if slash > lineStart {
            let previous = nsText.character(at: slash - 1)
            guard previous == Code.space || previous == Code.tab else { return false }
        }
        guard !isInCode(slash) else { return false }
        let before = nsText.substring(with: NSRange(location: lineStart, length: slash - lineStart))
        guard !LinkCompletion.isInInlineCode(before, at: slash - lineStart) else { return false }
        // A table in a callout or quote has its rows after the quote marks.
        let line = nsText.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))
        guard line.drop(while: { $0 == " " || $0 == "\t" || $0 == ">" }).first != "|" else { return false }
        return LinkCompletion.context(in: text, caret: slash, isInCode: isInCode) == nil
    }

    /// Works out code from the text alone, for callers without the editor's analysis at hand.
    public static func opens(at slash: Int, in text: String) -> Bool {
        let preview = LivePreview.analyze(text)
        return opens(at: slash, in: text, isInCode: preview.isInsideCode)
    }

    /// Where the menu opens after a keystroke typed `typed` and left `text` and `selection` as they are. Only a `/`
    /// typed alone opens it, right before the caret and where `opens(at:in:isInCode:)` allows. `typed` is nil when no
    /// keystroke made the edit, as with a deletion, a paste, a drop, Undo or Redo, and as in Notion those never open it.
    public static func opening(typed: String?, in text: String, selection: NSRange, isInCode: (Int) -> Bool) -> Int? {
        guard typed == "/", selection.length == 0 else { return nil }
        let slash = selection.location - 1
        return opens(at: slash, in: text, isInCode: isInCode) ? slash : nil
    }

    /// Where the menu's `/` is after an edit. `open` is the `/` of the menu showing before it, or nil while it's
    /// closed. An open menu follows any edit, Backspace included, while `query` still reads what's typed after its `/`.
    /// Otherwise the menu opens only where `opening(typed:in:selection:isInCode:)` allows.
    public static func slashAfterEdit(open: Int?, typed: String?, in text: String, selection: NSRange, isInCode: (Int) -> Bool) -> Int? {
        if let open, selection.length == 0, query(in: text, slash: open, caret: selection.location) != nil {
            return open
        }
        return opening(typed: typed, in: text, selection: selection, isInCode: isInCode)
    }

    /// What's typed between the `/` at `slash` and the caret. Nil once the menu should close: the `/` is gone, the
    /// caret went back to it or onto another line, or what's typed starts with a space or holds a `/` or a bracket,
    /// which starts a link.
    public static func query(in text: String, slash: Int, caret: Int) -> String? {
        let nsText = text as NSString
        guard slash >= 0, slash < caret, caret <= nsText.length, nsText.character(at: slash) == Code.slash else { return nil }
        let typed = nsText.substring(with: NSRange(location: slash + 1, length: caret - slash - 1))
        guard typed.first?.isWhitespace != true, !typed.contains(where: { $0.isNewline || "/[]".contains($0) }) else { return nil }
        return typed
    }

    /// The commands that match `query`, best first. The title has to hold the query's letters in order, as Quick Open
    /// finds files, or one of the command's other words has to start with them. An empty query lists them all as given.
    public static func matches(_ query: String, in commands: [SlashCommand]) -> [SlashCommandMatch] {
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else {
            return commands.map { SlashCommandMatch(command: $0, highlights: []) }
        }
        var found: [(match: SlashCommandMatch, score: Int, order: Int)] = []
        for (order, command) in commands.enumerated() {
            let title = FuzzyMatch(pattern, in: FuzzyText(command.title))
            let keyword = command.keywords
                .filter { FuzzyPattern($0).characters.starts(with: pattern.characters) }
                .compactMap { FuzzyMatch(pattern, in: FuzzyText($0))?.score }.max()
            guard title != nil || keyword != nil else { continue }
            let score = max(title?.score ?? .min, keyword ?? .min)
            found.append((SlashCommandMatch(command: command, highlights: title?.positions ?? []), score, order))
        }
        return found.sorted { $0.score == $1.score ? $0.order < $1.order : $0.score > $1.score }.map(\.match)
    }

    /// Whether the menu closes when nothing matches `query`. As in Notion, it closes once the query has a space, and
    /// until then it shows that nothing matched.
    public static func closesWithoutMatches(_ query: String) -> Bool {
        query.contains(where: \.isWhitespace)
    }

    /// What picking `command` does when the `/` and what's typed after it span `typed`. They go, and the line becomes
    /// the block or the block goes in. `inserted` is the text a date or time command writes. `closesBrackets` adds
    /// `]]` after a link's `[[`, as Auto pair brackets does when `[[` is typed.
    public static func edit(
        for command: SlashCommand, in text: String, replacing typed: NSRange, inserting inserted: String = "", closesBrackets: Bool = false
    ) -> SlashEdit {
        let removed = (text as NSString).replacingCharacters(in: typed, with: "")
        // An empty list item gives up its line to the block too.
        let (base, caret) = switch command {
        case .callout, .table, .divider: clearingEmptyMarker(in: removed, at: typed.location)
        default: (removed, typed.location)
        }
        let here = NSRange(location: caret, length: 0)
        var table: Int?
        let change: TextChange
        switch command {
        case .heading1: change = MarkdownFormatting.toggle(.heading(1), in: base, selection: here)
        case .heading2: change = MarkdownFormatting.toggle(.heading(2), in: base, selection: here)
        case .heading3: change = MarkdownFormatting.toggle(.heading(3), in: base, selection: here)
        case .todoList: change = todo(in: base, at: caret)
        case .bulletedList: change = list(.bulletList, in: base, at: caret)
        case .numberedList: change = list(.numberedList, in: base, at: caret)
        case .quote: change = quote(in: base, at: caret)
        case .callout: change = MarkdownFormatting.insertCallout(in: base, selection: here)
        case .codeBlock: change = fencedBlock("```", in: base, at: caret)
        case .mathBlock: change = fencedBlock("$$", in: base, at: caret)
        case .table:
            let (insertion, start) = MarkdownTable.insertion(below: here, in: base as NSString)
            change = TextChange(edits: [insertion], selection: NSRange(location: insertion.caret ?? NSMaxRange(insertion.range), length: 0))
            table = start
        case .divider: change = MarkdownFormatting.insertRule(in: base, selection: here)
        case .linkToNote, .embed:
            let link = command == .embed ? "![[" : "[["
            change = insertion(link + (closesBrackets ? "]]" : ""), at: caret, caretOffset: (link as NSString).length)
        case .insertTemplate: change = TextChange(edits: [], selection: here)
        case .insertCurrentDate, .insertCurrentTime: change = insertion(inserted, at: caret, caretOffset: (inserted as NSString).length)
        }
        let final = applying(change.edits, to: base)
        let edits = TextEdit.change(from: text, to: final).map { [$0] } ?? []
        return SlashEdit(change: TextChange(edits: edits, selection: change.selection), table: table)
    }

    // MARK: Lines

    /// Makes the caret's line a to-do. A task stays as it is, a list item gets a box after its marker, and any other
    /// line becomes `- [ ] ` with its text.
    private static func todo(in text: String, at caret: Int) -> TextChange {
        let (range, line) = self.line(at: caret, in: text)
        if line.box != nil {
            return TextChange(edits: [], selection: NSRange(location: caret, length: 0))
        }
        if line.list != nil {
            let box = NSRange(location: range.location + line.boxStart, length: line.heading.utf16.count)
            return replacingPrefix(TextEdit(range: box, replacement: "[ ] "), of: range, line: line, caret: caret)
        }
        let prefix = NSRange(location: range.location, length: line.prefixLength)
        return replacingPrefix(TextEdit(range: prefix, replacement: line.quote + line.indentation + "- [ ] "), of: range, line: line, caret: caret)
    }

    /// Makes the caret's line a bullet or numbered list item. A line that already is one stays as it is, where the
    /// Format menu's command would take the marker off.
    private static func list(_ style: MarkdownFormatting.LineStyle, in text: String, at caret: Int) -> TextChange {
        let (_, line) = self.line(at: caret, in: text)
        let isAlready = switch (style, line.list) {
        case (.bulletList, .bullet?), (.numberedList, .ordered?): line.box == nil && line.heading.isEmpty
        default: false
        }
        guard !isAlready else { return TextChange(edits: [], selection: NSRange(location: caret, length: 0)) }
        return MarkdownFormatting.toggle(style, in: text, selection: NSRange(location: caret, length: 0))
    }

    /// The caret's line as a quote: its list marker, box or heading marks go, and a line already quoted with nothing
    /// else before its text stays as it is.
    private static func quote(in text: String, at caret: Int) -> TextChange {
        let (range, line) = self.line(at: caret, in: text)
        let marks = quoteMarks(of: line)
        if !marks.isEmpty, line.list == nil, line.box == nil, line.heading.isEmpty {
            return TextChange(edits: [], selection: NSRange(location: caret, length: 0))
        }
        let prefix = NSRange(location: range.location, length: line.prefixLength)
        return replacingPrefix(TextEdit(range: prefix, replacement: marks.isEmpty ? "> " : line.quote), of: range, line: line, caret: caret)
    }

    /// A code or math block in place of the caret's line, with the line's text inside it and the caret after that
    /// text. A callout's first line stays, and the empty block goes under it.
    private static func fencedBlock(_ fence: String, in text: String, at caret: Int) -> TextChange {
        let (range, line) = self.line(at: caret, in: text)
        let lead = quoteMarks(of: line) + (line.list == nil ? line.indentation : "")
        let isCalloutTitle = line.quote.contains("[!")
        let content = isCalloutTitle ? "" : String(line.content.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
        let opening = lead + fence + "\n" + lead
        let block = opening + content + "\n" + lead + fence
        if isCalloutTitle {
            let edit = TextEdit(range: NSRange(location: NSMaxRange(range), length: 0), replacement: "\n" + block)
            return TextChange(edits: [edit], selection: NSRange(location: NSMaxRange(range) + 1 + (opening as NSString).length, length: 0))
        }
        let edit = TextEdit(range: range, replacement: block)
        return TextChange(edits: [edit], selection: NSRange(location: range.location + ((opening + content) as NSString).length, length: 0))
    }

    /// A list item, task or heading with no text loses its marker before a block takes its line, keeping only its
    /// quote marks. Returns the text and where the caret is in it.
    private static func clearingEmptyMarker(in text: String, at caret: Int) -> (String, Int) {
        let (range, line) = self.line(at: caret, in: text)
        guard line.content.allSatisfy({ $0 == " " || $0 == "\t" }), line.list != nil || line.box != nil || !line.heading.isEmpty else {
            return (text, caret)
        }
        let marks = quoteMarks(of: line)
        return ((text as NSString).replacingCharacters(in: range, with: marks), range.location + (marks as NSString).length)
    }

    // MARK: Helpers

    private static func line(at caret: Int, in text: String) -> (NSRange, MarkdownLine) {
        let nsText = text as NSString
        let range = EditingRules.contentRange(ofLineAt: caret, in: nsText)
        return (range, MarkdownLine(nsText.substring(with: range)))
    }

    /// The `>` marks before a line's text, without a callout's type.
    private static func quoteMarks(of line: MarkdownLine) -> String {
        String(line.quote.prefix { $0 == " " || $0 == "\t" || $0 == ">" })
    }

    /// `edit` changes the prefix of the line at `range`. The caret keeps its place in the text after the prefix.
    private static func replacingPrefix(_ edit: TextEdit, of range: NSRange, line: MarkdownLine, caret: Int) -> TextChange {
        let shift = (edit.replacement as NSString).length - edit.range.length
        let textStart = range.location + line.prefixLength
        let location = caret >= textStart ? caret + shift : textStart + shift
        return TextChange(edits: [edit], selection: NSRange(location: location, length: 0))
    }

    private static func insertion(_ string: String, at location: Int, caretOffset: Int) -> TextChange {
        TextChange(edits: [TextEdit(range: NSRange(location: location, length: 0), replacement: string)], selection: NSRange(location: location + caretOffset, length: 0))
    }

    /// Applies `edits`, which are made against `text`, in order and without overlapping.
    private static func applying(_ edits: [TextEdit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.reversed() {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return result as String
    }

    private enum Code {
        static let slash = UInt16(UInt8(ascii: "/"))
        static let space = UInt16(UInt8(ascii: " "))
        static let tab = UInt16(UInt8(ascii: "\t"))
    }
}
