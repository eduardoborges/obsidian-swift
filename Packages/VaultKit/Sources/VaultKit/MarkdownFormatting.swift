import Foundation

/// What a formatting command does to the note: edits in order that don't overlap, made against the text as it was,
/// and the range to select once they're made.
public struct TextChange: Equatable, Sendable {
    public let edits: [TextEdit]
    public let selection: NSRange

    public init(edits: [TextEdit], selection: NSRange) {
        self.edits = edits
        self.selection = selection
    }
}

/// The Format menu's commands, as Obsidian's editor makes them: each returns the Markdown edits for the text and the
/// selection, in UTF-16 offsets like `NSTextView`.
public enum MarkdownFormatting {
    public enum InlineStyle: CaseIterable, Sendable {
        case bold, italic, strikethrough, highlight, code

        /// What the command writes on each side.
        var delimiter: String {
            switch self {
            case .bold: "**"
            case .italic: "*"
            case .strikethrough: "~~"
            case .highlight: "=="
            case .code: "`"
            }
        }
    }

    public enum LineStyle: Equatable, Sendable {
        /// A plain paragraph: no heading marks and no list marker.
        case body
        case heading(Int)
        case bulletList
        case numberedList
        case quote
    }

    // MARK: Inline

    /// Wraps the selection in the style's delimiters, or takes them off when it already has them, inside or just
    /// outside the selection, or around the phrase it's in. Without a selection it works on the word at the caret, or
    /// on the whole link or tag that word is part of. With no word there, it types an empty pair, or removes the empty
    /// pair the caret sits in. Each line of a selection gets its own pair, past its list marker or heading marks,
    /// since the style can't run from one block into the next. A span of the style that the selection reaches into
    /// joins the new one.
    public static func toggle(_ style: InlineStyle, in text: String, selection: NSRange) -> TextChange? {
        let nsText = text as NSString
        let delimiter = style.delimiter
        let width = (delimiter as NSString).length

        guard selection.length > 0 || wordRange(at: selection.location, in: nsText) != nil else {
            let caret = selection.location
            if let found = styled(NSRange(location: caret, length: 0), style, in: nsText) {
                let edits = [
                    TextEdit(range: NSRange(location: caret - found, length: found), replacement: "", caret: nil),
                    TextEdit(range: NSRange(location: caret, length: found), replacement: "", caret: nil),
                ]
                return TextChange(edits: edits, selection: NSRange(location: caret - found, length: 0))
            }
            let edit = TextEdit(range: NSRange(location: caret, length: 0), replacement: delimiter + delimiter, caret: nil)
            return TextChange(edits: [edit], selection: NSRange(location: caret + width, length: 0))
        }

        let targets: [NSRange] = if selection.length == 0 {
            wordRange(at: selection.location, in: nsText).map { word in [inlineMatch(holding: word, in: nsText) ?? word] } ?? []
        } else {
            lines(covering: selection, in: nsText).compactMap { line in
                let start = max(selection.location, contentStart(of: line, in: nsText))
                let end = min(NSMaxRange(selection), NSMaxRange(line))
                return end > start ? trimmingWhitespace(NSRange(location: start, length: end - start), in: nsText) : nil
            }
        }
        guard !targets.isEmpty else { return nil }

        // The delimiters can sit inside the selection or the word too, as after wrapping two lines and selecting
        // from the first one's text to the last one's. Or further out, when the caret is in one word of a styled
        // phrase.
        let cores = targets.map { core(of: $0, style, in: nsText) }
        let lineRanges = targets.map { EditingRules.contentRange(ofLineAt: $0.location, in: nsText) }
        let spans = spans(of: style, in: text, lines: lineRanges)
        let found: [StyledSpan?] = cores.map { core in
            if let count = styled(core, style, in: nsText) {
                StyledSpan(open: NSRange(location: core.location - count, length: count), close: NSRange(location: NSMaxRange(core), length: count))
            } else {
                span(around: core, in: spans)
            }
        }
        let isStyled = found.allSatisfy { $0 != nil }

        var edits: [TextEdit] = []
        if isStyled {
            // Lines of one span share its delimiters.
            var delimiters: [NSRange] = []
            for case let span? in found {
                for range in [span.open, span.close] where !delimiters.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                    delimiters.append(range)
                }
            }
            edits = delimiters.sorted { $0.location < $1.location }.map { TextEdit(range: $0, replacement: "", caret: nil) }
        } else {
            for (index, target) in targets.enumerated() where found[index] == nil {
                // Spans of the style that the target reaches into, on its line, end up inside the new pair, so
                // their own delimiters go.
                let reached = spans.filter { span in
                    NSIntersectionRange(span.range, target).length > 0
                        && NSIntersectionRange(span.range, lineRanges[index]) == span.range
                }
                let start = reached.map(\.range.location).reduce(target.location, min)
                let end = reached.map { NSMaxRange($0.range) }.reduce(NSMaxRange(target), max)
                edits.append(TextEdit(range: NSRange(location: start, length: 0), replacement: delimiter, caret: nil))
                edits += reached.flatMap { [$0.open, $0.close] }.sorted { $0.location < $1.location }
                    .map { TextEdit(range: $0, replacement: "", caret: nil) }
                edits.append(TextEdit(range: NSRange(location: end, length: 0), replacement: delimiter, caret: nil))
            }
        }

        if selection.length == 0 {
            // The caret stays in its word.
            let caret = isStyled ? TextEdit.location(selection.location, after: edits) : selection.location + width
            return TextChange(edits: edits, selection: NSRange(location: caret, length: 0))
        }
        // The selection keeps to the text inside the delimiters.
        let first = isStyled ? cores[0] : targets[0]
        let last = isStyled ? cores[cores.count - 1] : targets[targets.count - 1]
        let start = location(first.location, after: edits, afterInsertions: true)
        let end = TextEdit.location(NSMaxRange(last), after: edits)
        return TextChange(edits: edits, selection: NSRange(location: start, length: max(end - start, 0)))
    }

    /// The characters a style's delimiters use. `*` and `_` both make bold and italic.
    private static func delimiterCharacters(_ style: InlineStyle) -> [unichar] {
        switch style {
        case .bold, .italic: [0x2A, 0x5F]
        case .strikethrough: [0x7E]
        case .highlight: [0x3D]
        case .code: [0x60]
        }
    }

    /// `range` without the delimiter characters at either end, unless nothing else is in it.
    private static func core(of range: NSRange, _ style: InlineStyle, in text: NSString) -> NSRange {
        let characters = delimiterCharacters(style)
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, characters.contains(text.character(at: start)) { start += 1 }
        while end > start, characters.contains(text.character(at: end - 1)) { end -= 1 }
        return end > start ? NSRange(location: start, length: end - start) : range
    }

    /// How many delimiter characters to take off each side of `range` when the text around it has the style. Runs of
    /// `*` or `_` count for both bold and italic: three is both, two bold and one italic.
    static func styled(_ range: NSRange, _ style: InlineStyle, in text: NSString) -> Int? {
        for character in delimiterCharacters(style) {
            let before = run(of: character, from: range.location, forward: false, limit: 0, in: text)
            let after = run(of: character, from: NSMaxRange(range), forward: true, limit: text.length, in: text)
            let count = min(before, after)
            switch style {
            case .bold where count >= 2: return 2
            case .italic where count % 2 == 1: return 1
            case .strikethrough where count >= 2, .highlight where count >= 2: return 2
            case .code where count >= 1: return 1
            default: continue
            }
        }
        return nil
    }

    /// How many `character`s in a row start at `location` going forward, or end there going backward.
    private static func run(of character: unichar, from location: Int, forward: Bool, limit: Int, in text: NSString) -> Int {
        var count = 0
        if forward {
            while location + count < limit, text.character(at: location + count) == character { count += 1 }
        } else {
            while location - count > limit, text.character(at: location - count - 1) == character { count += 1 }
        }
        return count
    }

    /// The word the caret is in or touches: letters, digits and underscores.
    static func wordRange(at caret: Int, in text: NSString) -> NSRange? {
        func isWordCharacter(_ index: Int) -> Bool {
            guard index >= 0, index < text.length else { return false }
            let range = text.rangeOfComposedCharacterSequence(at: index)
            return text.substring(with: range).allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
        }
        var start = caret
        while isWordCharacter(start - 1) { start -= 1 }
        var end = caret
        while isWordCharacter(end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    // MARK: Links

    /// Obsidian's Insert Markdown link: `[selection]()` with the caret between the parentheses, or `[](url)` with the
    /// caret between the brackets when the selection is a web address. With nothing selected, `[]()`.
    public static func insertLink(in text: String, selection: NSRange) -> TextChange {
        let selected = (text as NSString).substring(with: selection)
        let isAddress = selected.range(of: #"^(?:[A-Za-z][A-Za-z0-9+.-]*://|www\.)\S+$"#, options: .regularExpression) != nil
        let replacement = isAddress ? "[](\(selected))" : "[\(selected)]()"
        let caret = isAddress || selection.length == 0
            ? selection.location + 1
            : selection.location + (replacement as NSString).length - 1
        return TextChange(edits: [TextEdit(range: selection, replacement: replacement, caret: nil)], selection: NSRange(location: caret, length: 0))
    }

    // MARK: Lines

    /// Makes every selected line, or the caret's line, the style asked for. A list or a quote that every line
    /// already has goes away instead, and a heading or body style the lines have already stays as it is. Blank lines
    /// inside the selection stay blank, except in a quote, which they keep going with `>`.
    public static func toggle(_ style: LineStyle, in text: String, selection: NSRange) -> TextChange {
        let nsText = text as NSString
        let ranges = lines(covering: selection, in: nsText)
        let lines = ranges.map { MarkdownLine(nsText.substring(with: $0)) }
        let filled = lines.filter { !$0.isBlank }
        // A blank line on its own takes the style, so typing can follow it.
        let styled = filled.isEmpty ? lines : filled

        let prefixes: [String?]
        switch style {
        case .body:
            prefixes = lines.map { $0.isBlank || ($0.list == nil && $0.heading.isEmpty) ? nil : $0.quote }
        case .heading(let level):
            let marks = String(repeating: "#", count: min(max(level, 1), 6)) + " "
            prefixes = lines.map { line in
                (line.isBlank && !filled.isEmpty) || (line.list == nil && line.heading == marks) ? nil : line.quote + marks
            }
        case .bulletList:
            let removes = styled.allSatisfy { if case .bullet = $0.list, $0.box == nil { true } else { false } }
            prefixes = lines.map { line in
                guard !(line.isBlank && !filled.isEmpty) else { return nil }
                if removes { return line.quote }
                if case .bullet = line.list, line.box == nil, line.heading.isEmpty { return nil }
                let marker = if case .bullet(let marker) = line.list { marker } else { "- " }
                return line.quote + line.indentation + marker
            }
        case .numberedList:
            let removes = styled.allSatisfy { if case .ordered = $0.list, $0.box == nil { true } else { false } }
            var next: [String: Int] = [:]
            // A list right above goes on counting.
            if let first = ranges.first, first.location > 0 {
                let above = MarkdownLine(nsText.substring(with: EditingRules.contentRange(ofLineAt: first.location - 1, in: nsText)))
                if case .ordered(let number, _) = above.list {
                    next[above.quote + above.indentation] = number + 1
                }
            }
            prefixes = lines.map { line in
                guard !(line.isBlank && !filled.isEmpty) else { return nil }
                if removes { return line.quote }
                let key = line.quote + line.indentation
                let number = next[key] ?? 1
                next[key] = number + 1
                let delimiter = if case .ordered(_, let delimiter) = line.list { delimiter } else { ". " }
                return key + "\(number)" + delimiter
            }
        case .quote:
            // Only the quote marks change, so the rest of each prefix stays.
            let removes = styled.allSatisfy { !$0.quote.isEmpty }
            var edits: [TextEdit] = []
            for (range, line) in zip(ranges, lines) {
                if removes {
                    guard !line.quote.isEmpty else { continue }
                    edits.append(TextEdit(range: NSRange(location: range.location, length: line.quote.utf16.count), replacement: line.withoutOuterQuote, caret: nil))
                } else {
                    edits.append(TextEdit(range: NSRange(location: range.location, length: 0), replacement: line.isBlank ? ">" : "> ", caret: nil))
                }
            }
            return TextChange(edits: edits, selection: mappedPastPrefixes(selection, after: edits))
        }
        return change(replacing: prefixes, of: lines, in: ranges, selection: selection, in: nsText)
    }

    /// Obsidian 1.15's Toggle checkbox status. The lines change together. While any line has no box, the ones
    /// without get an empty box and the others lose theirs. Otherwise, while any box is empty, every box gets an
    /// `x`. Otherwise every box is emptied, whatever character it held. A line that isn't a list item becomes a
    /// bullet first. In a selection of several lines, blank ones stay as they are. Nil when only blank lines are
    /// selected.
    public static func toggleChecklist(in text: String, selection: NSRange) -> TextChange? {
        let nsText = text as NSString
        var ranges = lines(covering: selection, in: nsText)
        if ranges.count > 1 {
            ranges = ranges.filter { !nsText.substring(with: $0).allSatisfy(\.isWhitespace) }
        }
        guard !ranges.isEmpty else { return nil }
        let lines = ranges.map { ChecklistLine(nsText.substring(with: $0)) }
        let addsBoxes = lines.contains { $0.box == nil }
        let checks = lines.contains { $0.box == " " }
        var edits: [TextEdit] = []
        for (range, line) in zip(ranges, lines) {
            let item = line.lead + (line.marker ?? "- ")
            let prefix = if addsBoxes {
                line.box == nil ? item + "[ ] " : item
            } else {
                item + (checks ? "[x] " : "[ ] ")
            }
            if prefix != line.prefix {
                edits.append(TextEdit(range: NSRange(location: range.location, length: line.prefix.utf16.count), replacement: prefix, caret: nil))
            }
        }
        return TextChange(edits: edits, selection: mappedPastPrefixes(selection, after: edits))
    }

    /// Edits that put `prefixes` in place of each line's prefix. A nil prefix leaves its line alone.
    private static func change(replacing prefixes: [String?], of lines: [MarkdownLine], in ranges: [NSRange], selection: NSRange, in text: NSString) -> TextChange {
        var edits: [TextEdit] = []
        for (index, prefix) in prefixes.enumerated() {
            guard let prefix, prefix != lines[index].prefix else { continue }
            edits.append(TextEdit(range: NSRange(location: ranges[index].location, length: lines[index].prefixLength), replacement: prefix, caret: nil))
        }
        return TextChange(edits: edits, selection: mappedPastPrefixes(selection, after: edits))
    }

    // MARK: Inserting blocks

    /// Puts the selected lines, or the caret's line, in a `> [!note]` callout. On a blank line, the caret goes after
    /// `> [!note] `, where the callout's title goes. Lines inside a quote or callout get the new callout nested in it,
    /// after the quote marks they share with the line above, so the outer one stays whole. Under a line quoted
    /// deeper, a line of the outer marks goes before the callout, or its first line would carry on that quote. When
    /// the outer quote goes on with text below, a line of its marks goes after the callout too. A callout's title
    /// takes its body along, so that callout goes inside the new one whole.
    public static func insertCallout(in text: String, selection: NSRange) -> TextChange {
        let nsText = text as NSString
        let ranges = extendingThroughCalloutBody(lines(covering: selection, in: nsText), in: nsText)
        let (depth, depthAbove) = quoteDepths(of: ranges[0], in: nsText)
        // The outer quote marks are part of each edit, so a caret before them still lands in the line's text.
        func outerMarks(of line: NSRange) -> NSRange {
            let end = MarkdownTable.quoteMarks(in: nsText, from: line.location, to: NSMaxRange(line), upTo: depth).end
            return NSRange(location: line.location, length: end - line.location)
        }
        let lineBreak = self.lineBreak(endingLine: ranges[0], in: nsText)
        let firstOuter = nsText.substring(with: outerMarks(of: ranges[0]))
        let separator = depthAbove > depth ? String(firstOuter.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed()) + lineBreak : ""
        let header = separator + spaced(firstOuter) + "> [!note]"
        func textAfterOuterMarks(of line: NSRange) -> String {
            let marks = outerMarks(of: line)
            return nsText.substring(with: NSRange(location: NSMaxRange(marks), length: NSMaxRange(line) - NSMaxRange(marks)))
        }
        func isBlank(_ text: String) -> Bool { text.allSatisfy { $0 == " " || $0 == "\t" } }
        // Under a callout whose last line has text, the next line of the same quote would carry on that text inside
        // the callout, so a line of the outer marks goes after the callout to end it. When the last line is quoted
        // deeper, the next line already carried on its text, and that stays as it was.
        func closing(after last: NSRange, hasText: Bool) -> TextEdit? {
            let end = NSMaxRange(nsText.lineRange(for: NSRange(location: last.location, length: 0)))
            guard depth > 0, hasText, end > NSMaxRange(last), end < nsText.length else { return nil }
            guard MarkdownTable.quoteMarks(in: nsText, from: last.location, to: NSMaxRange(last), upTo: .max).count <= depth else { return nil }
            let next = EditingRules.contentRange(ofLineAt: end, in: nsText)
            let nextMarks = MarkdownTable.quoteMarks(in: nsText, from: next.location, to: NSMaxRange(next), upTo: depth)
            guard nextMarks.count == depth, !isBlank(textAfterOuterMarks(of: next)) else { return nil }
            let marks = nsText.substring(with: outerMarks(of: next))
            let line = String(marks.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            return TextEdit(range: NSRange(location: NSMaxRange(last), length: 0), replacement: self.lineBreak(endingLine: last, in: nsText) + line, caret: nil)
        }
        let first = MarkdownLine(nsText.substring(with: ranges[0]))
        if ranges.count == 1, first.isBlank, !first.isCalloutTitle {
            let replacement = header + " "
            let edit = TextEdit(range: ranges[0], replacement: replacement, caret: nil)
            let edits = [edit] + [closing(after: ranges[0], hasText: true)].compactMap { $0 }
            return TextChange(edits: edits, selection: NSRange(location: ranges[0].location + (replacement as NSString).length, length: 0))
        }
        var edits: [TextEdit] = []
        for (index, range) in ranges.enumerated() {
            let marks = outerMarks(of: range)
            let outer = nsText.substring(with: marks)
            // A line with nothing after the outer marks gets a bare `>`. A line with its own marks or text gets `> `.
            let prefix = (index == 0 ? header + lineBreak : "") + spaced(outer) + (isBlank(textAfterOuterMarks(of: range)) ? ">" : "> ")
            edits.append(TextEdit(range: marks, replacement: prefix, caret: nil))
        }
        // The closing line goes after the selection, so it's left out of mapping it.
        let mapped = mappedPastPrefixes(selection, after: edits)
        let last = ranges[ranges.count - 1]
        if let closing = closing(after: last, hasText: !isBlank(textAfterOuterMarks(of: last))) {
            edits.append(closing)
        }
        return TextChange(edits: edits, selection: mapped)
    }

    /// Quote marks copied from a line, with a space after the last `>` if the line had none.
    private static func spaced(_ marks: String) -> String {
        marks.hasSuffix(">") ? marks + " " : marks
    }

    /// `ranges`, with the lines under them that belong to a callout whose title is among them: those quoted at least
    /// as deep as the title.
    private static func extendingThroughCalloutBody(_ ranges: [NSRange], in text: NSString) -> [NSRange] {
        let depth = { (line: NSRange) in MarkdownTable.quoteMarks(in: text, from: line.location, to: NSMaxRange(line), upTo: .max).count }
        let titles = ranges.filter { MarkdownLine(text.substring(with: $0)).isCalloutTitle }
        guard let titleDepth = titles.map(depth).min() else { return ranges }
        var ranges = ranges
        while let last = ranges.last {
            let next = NSMaxRange(text.lineRange(for: NSRange(location: last.location, length: 0)))
            guard next > NSMaxRange(last), next < text.length else { break }
            let line = EditingRules.contentRange(ofLineAt: next, in: text)
            guard depth(line) >= titleDepth else { break }
            ranges.append(line)
        }
        return ranges
    }

    /// How many quote marks `line` shares with the line above it, which is the depth of the quote or callout it sits
    /// in, and how many the line above has.
    private static func quoteDepths(of line: NSRange, in text: NSString) -> (shared: Int, above: Int) {
        guard line.location > 0 else { return (0, 0) }
        let above = EditingRules.contentRange(ofLineAt: line.location - 1, in: text)
        let depth = { (line: NSRange) in MarkdownTable.quoteMarks(in: text, from: line.location, to: NSMaxRange(line), upTo: .max).count }
        let depthAbove = depth(above)
        return (min(depth(line), depthAbove), depthAbove)
    }

    /// A `---` rule on the caret's line when it's blank, or on a new line under it, with a blank line before it so
    /// the line above doesn't become a heading, and the caret on a new line after it. In a callout, those lines keep
    /// the quote marks, and a callout's first line counts as text even without a title. In a plain quote the rule
    /// goes under the quote.
    public static func insertRule(in text: String, selection: NSRange) -> TextChange {
        let nsText = text as NSString
        func isEmpty(_ line: NSRange) -> Bool {
            let parsed = MarkdownLine(nsText.substring(with: line))
            return parsed.isBlank && !parsed.isCalloutTitle
        }
        let line = EditingRules.contentRange(ofLineAt: NSMaxRange(selection), in: nsText)
        let isQuoted = MarkdownTable.quoteMarks(in: nsText, from: line.location, to: NSMaxRange(line), upTo: 1).count > 0
        let isInCallout = isQuoted && CalloutType.callout(at: line.location, in: LivePreview.analyze(text).blocks, text: nsText) != nil
        let marksEnd = MarkdownTable.quoteMarks(in: nsText, from: line.location, to: NSMaxRange(line), upTo: isInCallout ? .max : 0).end
        let marks = nsText.substring(with: NSRange(location: line.location, length: marksEnd - line.location))
        let blankLine = String(marks.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
        let isBlank = isEmpty(line)
        let location = isBlank ? line.location : NSMaxRange(line)
        let lineBreak = self.lineBreak(endingLine: line, in: nsText)
        let lead: String
        if !isBlank {
            lead = lineBreak + blankLine + lineBreak
        } else if line.location == 0 {
            // A note that starts with `---` reads as frontmatter.
            lead = marks.isEmpty ? lineBreak : ""
        } else {
            let above = EditingRules.contentRange(ofLineAt: line.location - 1, in: nsText)
            lead = isEmpty(above) ? "" : blankLine + lineBreak
        }
        let replacement = lead + spaced(marks) + "---" + lineBreak + spaced(marks)
        let edit = TextEdit(range: NSRange(location: location, length: isBlank ? line.length : 0), replacement: replacement, caret: nil)
        return TextChange(edits: [edit], selection: NSRange(location: location + (replacement as NSString).length, length: 0))
    }

    /// Deletes the selected lines, or the caret's line, with their line breaks. The caret goes to the start of the
    /// line that takes their place, or to the end of the line above after the note's last line.
    public static func deleteLines(in text: String, selection: NSRange) -> TextChange? {
        let nsText = text as NSString
        guard nsText.length > 0 else { return nil }
        let ranges = lines(covering: selection, in: nsText)
        guard let first = ranges.first, let last = ranges.last else { return nil }
        var range = NSRange(location: first.location, length: NSMaxRange(nsText.lineRange(for: NSRange(location: last.location, length: 0))) - first.location)
        // The last line has no break of its own, so the one before it goes, unless that break closes the
        // frontmatter, which the editor keeps whole.
        let frontmatterEnd = Frontmatter.find(in: text).map { NSRange($0.blockRange, in: text).upperBound } ?? 0
        if NSMaxRange(range) == nsText.length, NSMaxRange(range) == NSMaxRange(last), range.location > frontmatterEnd {
            range = NSRange(location: range.location - 1, length: range.length + 1)
        }
        return TextChange(edits: [TextEdit(range: range, replacement: "", caret: nil)], selection: NSRange(location: range.location, length: 0))
    }

    /// The caret's line with its line break, which Copy and Cut take when nothing is selected.
    public static func lineRange(at caret: Int, in text: String) -> NSRange {
        (text as NSString).lineRange(for: NSRange(location: caret, length: 0))
    }

    // MARK: Helpers

    /// The lines the selection covers, without their line breaks. A line the selection only reaches the start of
    /// isn't one of them.
    static func lines(covering selection: NSRange, in text: NSString) -> [NSRange] {
        var lines: [NSRange] = []
        var location = selection.location
        repeat {
            let line = EditingRules.contentRange(ofLineAt: location, in: text)
            lines.append(line)
            let next = NSMaxRange(text.lineRange(for: NSRange(location: line.location, length: 0)))
            guard next > line.location else { break }
            location = next
        } while location < NSMaxRange(selection)
        return lines
    }

    /// The line break that ends `line`, or for the note's last line, the one the note uses.
    static func lineBreak(endingLine line: NSRange, in text: NSString) -> String {
        let end = NSMaxRange(text.lineRange(for: NSRange(location: line.location, length: 0)))
        if end > NSMaxRange(line) {
            return text.substring(with: NSRange(location: NSMaxRange(line), length: end - NSMaxRange(line)))
        }
        return text.range(of: "\r\n").location != NSNotFound ? "\r\n" : "\n"
    }

    /// Where a line's text starts, past its quote marks, list marker, task box, heading marks or callout type.
    static func contentStart(of line: NSRange, in text: NSString) -> Int {
        line.location + MarkdownLine(text.substring(with: line)).prefixLength
    }

    private static func trimmingWhitespace(_ range: NSRange, in text: NSString) -> NSRange? {
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, isWhitespace(text.character(at: start)) { start += 1 }
        while end > start, isWhitespace(text.character(at: end - 1)) { end -= 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private static func isWhitespace(_ character: unichar) -> Bool {
        character == 0x20 || character == 0x09
    }

    /// `selection` once line prefixes are replaced. An end in a prefix, or at its start, moves past the new one, so
    /// the caret stays in the line's text.
    private static func mappedPastPrefixes(_ selection: NSRange, after edits: [TextEdit]) -> NSRange {
        func location(_ location: Int) -> Int {
            var shift = 0
            for edit in edits where edit.range.location <= location {
                let newLength = (edit.replacement as NSString).length
                if location <= NSMaxRange(edit.range) {
                    return edit.range.location + shift + newLength
                }
                shift += newLength - edit.range.length
            }
            return location + shift
        }
        let start = location(selection.location)
        let end = selection.length == 0 ? start : max(location(NSMaxRange(selection)), start)
        return NSRange(location: start, length: end - start)
    }

    private static func location(_ location: Int, after edits: [TextEdit], afterInsertions: Bool) -> Int {
        guard afterInsertions else { return TextEdit.location(location, after: edits) }
        let inserted = edits.filter { $0.range.location == location && $0.range.length == 0 }
            .reduce(0) { $0 + ($1.replacement as NSString).length }
        return TextEdit.location(location, after: edits) + inserted
    }
}

/// A line as Obsidian's Toggle checkbox status reads it, with Obsidian's pattern: `>` and spaces in any order, a
/// list marker and one space, then a one-character box and a space.
private struct ChecklistLine {
    let lead: String
    let marker: String?
    /// The character in the box.
    let box: String?
    /// The lead, the marker and the box with its space.
    let prefix: String

    init(_ line: String) {
        let nsLine = line as NSString
        let match = Self.regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length))
        func group(_ index: Int) -> String? {
            guard let range = match?.range(at: index), range.location != NSNotFound else { return nil }
            return nsLine.substring(with: range)
        }
        lead = group(1) ?? ""
        marker = group(2)
        box = group(3)
        prefix = group(0) ?? ""
    }

    private static let regex = try! NSRegularExpression(pattern: "^([>\\s]*)(?:([*+-] |\\d+[.)] )(?:\\[(.)\\] )?)?")
}

/// One line's block syntax, split into the parts the line styles change: quote marks, indentation, a list marker,
/// a task's box and heading marks, then the text.
struct MarkdownLine {
    enum List: Equatable {
        /// The marker with its spacing, as in `- `.
        case bullet(String)
        /// The delimiter keeps its spacing, as in `. `.
        case ordered(Int, String)
    }

    let quote: String
    let indentation: String
    let list: List?
    let box: String?
    let heading: String
    let content: String

    /// Groups: quote marks, a callout's type (part of the quote here), indentation, a bullet with its spacing, a
    /// number, its delimiter with spacing, a task's box with spacing, and heading marks with their spacing.
    private static let regex = try! NSRegularExpression(
        pattern: "^((?:[ \t]{0,3}>[ \t]?)*)(?:(\\[![A-Za-z][\\w-]*\\][+-]?[ \t]*)|([ \t]*)(?:(?:([-*+][ \t]+)|(\\d{1,9})([.)][ \t]+))(\\[\\X\\](?:[ \t]+|$))?)?(#{1,6}(?:[ \t]+|$))?)"
    )

    init(_ line: String) {
        let nsLine = line as NSString
        let match = Self.regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length))
        func group(_ index: Int) -> String? {
            guard let range = match?.range(at: index), range.location != NSNotFound else { return nil }
            return nsLine.substring(with: range)
        }
        quote = (group(1) ?? "") + (group(2) ?? "")
        indentation = group(3) ?? ""
        if let bullet = group(4) {
            list = .bullet(bullet)
        } else if let number = group(5).flatMap(Int.init), let delimiter = group(6) {
            list = .ordered(number, delimiter)
        } else {
            list = nil
        }
        box = group(7)
        heading = group(8) ?? ""
        content = nsLine.substring(from: min(match?.range.length ?? 0, nsLine.length))
    }

    private static func marker(_ list: List?) -> String? {
        switch list {
        case .bullet(let marker): marker
        case .ordered(let number, let delimiter): "\(number)" + delimiter
        case nil: nil
        }
    }

    /// Everything before the text.
    var prefix: String {
        quote + indentation + (Self.marker(list) ?? "") + (box ?? "") + heading
    }

    var prefixLength: Int { prefix.utf16.count }

    /// Where the box starts, or would go, after the list marker.
    var boxStart: Int { (quote + indentation + (Self.marker(list) ?? "")).utf16.count }

    var isBlank: Bool { content.allSatisfy(\.isWhitespace) && list == nil && heading.isEmpty }

    /// Whether the line opens a callout, as `> [!tip] Title` does. `isBlank` is true for one with no title.
    var isCalloutTitle: Bool { quote.contains("[!") }

    var isDone: Bool {
        guard let box else { return false }
        return box.dropFirst().first != " "
    }

    /// The quote marks without the outermost `>` and the space after it.
    var withoutOuterQuote: String {
        var rest = Substring(quote)
        while rest.first == " " || rest.first == "\t" { rest = rest.dropFirst() }
        guard rest.first == ">" else { return quote }
        rest = rest.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }
}
