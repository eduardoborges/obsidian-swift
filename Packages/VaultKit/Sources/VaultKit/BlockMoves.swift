import Foundation
import Markdown

/// Edit › Move Line Up, Move Line Down and Duplicate Line (Notion's ⇧⌘↑, ⇧⌘↓ and ⌘D). Lines move as Obsidian 1.15
/// moves them with Smart indent lists on.
///
/// The caret's line moves, or every line the selection touches. A list item brings the lines nested under it and
/// swaps with the item above or below it at its own level; the blank lines between the two stay put. When every item
/// at that level on both sides is numbered, each number stays where it was, and the lines nested under an item whose
/// number changes width move as far as its text, so they stay nested. Otherwise the first items on both sides trade
/// numbers when both have one. A first child moving up becomes the last child of the item before its parent, if
/// there is one. A last child moving down becomes the first child of its parent's next item. Any other line swaps
/// with the line next to it.
///
/// Beyond Obsidian, blocks move as one. A folded heading, list item or callout moves with the lines it hides, and a
/// line moving past one jumps over all of it. A folded heading moves past whole sections of its level or a higher
/// one, as Notion moves a collapsed block. Tables and code blocks move whole too, while the lines inside a code
/// block, or the rows of a table, move among themselves and stop at its edges. The frontmatter never moves, and
/// nothing moves into or past it. Nothing moves above the first line or below the last.
///
/// Folds are kept by the line they start on. Reading view and a freshly loaded editor fold a heading's whole section,
/// and every block of a list item but its first, so a move must leave each fold over the lines it hides now. When a
/// line would land in a folded section, it jumps on to the first place outside it, as under the heading that ends it.
/// Lines that end with a folded list item or callout pass one block per press, as a paragraph, a list item, a heading
/// or a table, and the blank lines between them stay put. When no place works, as for a folded heading going above
/// the lines before the first heading, nothing moves.
///
/// Folds the editor keeps but shows, as the source editor does, don't move as blocks. Their lines move one at a time.
/// A move that puts a line into one unfolds it, as Obsidian unfolds a fold that a list move cuts through, and a line
/// that leaves one leaves it folded over the rest. A callout folded by its `-` sign folds again when the note opens,
/// so nothing moves into it.
///
/// The lines being jumped over keep their text: the moving lines are removed from their place and inserted on the
/// other side. Only a number there can change, along with the indent of the lines under it when its width changes.
public enum BlockMoves {
    public enum Direction: Sendable {
        case up, down
    }

    /// The edits, plus the folds before them and the same folds after them, so the editor can fold them again and
    /// Undo and Redo can put them back. For Duplicate Line, the folds after it also hold the copies of the folds it
    /// copied.
    public struct Move: Equatable, Sendable {
        public let change: TextChange
        public let foldsBefore: [FoldRanges.Fold]
        public let foldsAfter: [FoldRanges.Fold]
    }

    /// Moves the caret's line, or the selected lines, one place up or down. Nil when nothing can move.
    /// - Parameters:
    ///   - blocks: The note's blocks, as `LivePreview` finds them.
    ///   - folded: The folds the editor has folded, which move and get jumped over whole.
    ///   - kept: Folds the editor keeps but shows, as the source editor does, whose lines move one at a time.
    public static func move(
        _ direction: Direction, in text: String, selection: NSRange, blocks: [LivePreview.Block],
        folded: [FoldRanges.Fold] = [], kept: [FoldRanges.Fold] = []
    ) -> Move? {
        let layout = LineLayout(text: text, blocks: blocks, folded: folded, kept: kept)
        return layout.move(direction, selection: selection)
    }

    /// Puts a copy of the caret's line, or of the selected lines, right below them, with the caret or the selection in
    /// the copy. A selection inside one line gets its copy right after it instead. Lines go as `move` moves them: with
    /// the lines nested under a list item, and whole when folded, a table or a code block. The copy of a folded block
    /// comes in folded, as Notion duplicates a collapsed block. Nil when the selection reaches the frontmatter.
    public static func duplicate(
        in text: String, selection: NSRange, blocks: [LivePreview.Block], folded: [FoldRanges.Fold] = [], kept: [FoldRanges.Fold] = []
    ) -> Move? {
        let nsText = text as NSString
        guard NSMaxRange(selection) <= nsText.length else { return nil }
        if selection.length > 0 {
            let selected = nsText.substring(with: selection)
            if !selected.contains(where: \.isNewline) {
                let end = NSMaxRange(selection)
                let change = TextChange(
                    edits: [TextEdit(range: NSRange(location: end, length: 0), replacement: selected)],
                    selection: NSRange(location: end, length: selection.length)
                )
                return Move(change: change, foldsBefore: [], foldsAfter: [])
            }
        }
        let layout = LineLayout(text: text, blocks: blocks, folded: folded, kept: kept)
        return layout.duplicate(selection: selection)
    }
}

/// The note's lines, broken at LF, CR and CRLF as cmark breaks them, with what has to stay whole.
private struct LineLayout {
    /// A code block, a table or the frontmatter, by line.
    struct Whole {
        enum Kind { case code, table, frontmatter }

        let kind: Kind
        let lines: ClosedRange<Int>
        /// The lines that move among themselves: a code block's code, a table's rows under its header, the
        /// frontmatter's YAML.
        let inner: ClosedRange<Int>?
    }

    /// What sits next to a moving list item.
    enum Neighbor {
        /// An item at the same level, with the lines nested under it.
        case sibling(ClosedRange<Int>)
        /// The parent of the moving item, above it, or the next item at the parent's level, below it.
        case shallower(line: Int)
        /// Text that isn't a list item: the moving lines swap with the line next to them.
        case paragraph
        /// Nothing to move past.
        case none
    }

    /// How a line starts, as far as moving lines is concerned.
    struct Shape {
        /// Holds only blank space and `>`.
        var isBlank = false
        /// How many `>` it starts with.
        var quotes = 0
        /// Where its text, or its list marker, starts after the quote marks, in columns, with tabs every 4.
        var column = 0
        /// For a list item, the column its text starts at, as CommonMark counts it. Nil for any other line.
        var contentColumn: Int?
        /// A numbered item's number.
        var number: NSRange?

        var isItem: Bool { contentColumn != nil }
    }

    /// Edits that move lines, before they're checked against the folds.
    struct Candidate {
        let edits: [TextEdit]
        let selection: NSRange
        /// Where the text the edits take apart goes.
        let places: [Relocation]
        /// Where the moving lines go, for a move that can try a place further on.
        var moving: Relocation?
        /// Where Duplicate Line puts its copy.
        var copy: Relocation?
    }

    /// Why a move fails the folds, and whether going further can fix it.
    enum Check {
        case move(BlockMoves.Move)
        /// The moving lines land in a folded fold, so a place past it can work.
        case landsInFold
        /// A folded heading among the moving lines takes in the lines after it, down to the next heading of `level`
        /// or a higher one.
        case takesLinesBelow(level: Int)
        case fails
    }

    let text: NSString
    let units: [UInt16]
    let blocks: [LivePreview.Block]
    /// Each line with its line break, when it has one.
    let lines: [NSRange]
    /// Where each line's text ends, before its line break.
    let contentEnds: [Int]
    let wholes: [Whole]
    /// The editor's folded folds that fit the text.
    let folded: [FoldRanges.Fold]
    /// Their lines.
    let folds: [FoldSpan]
    /// The folds the editor keeps but shows, that fit the text.
    let kept: [FoldRanges.Fold]
    /// What folds in the note now, worked out only when something is folded or kept.
    let foldsNow: FoldLines?
    /// Lines whose `- ` or `1. ` isn't a list marker: code, frontmatter and thematic breaks.
    let notItems: IndexSet

    init(text string: String, blocks: [LivePreview.Block], folded: [FoldRanges.Fold], kept: [FoldRanges.Fold]) {
        text = string as NSString
        units = Array(string.utf16)
        self.blocks = blocks
        (lines, contentEnds) = Self.lines(of: units)

        var wholes: [Whole] = []
        var notItems = IndexSet()
        for block in blocks where NSMaxRange(block.range) <= units.count {
            let first = Self.line(at: block.range.location, in: lines)
            let last = Self.line(at: max(block.range.location, NSMaxRange(block.range) - 1), in: lines)
            switch block.kind {
            case .frontmatter:
                wholes.append(Whole(kind: .frontmatter, lines: first...last, inner: Self.range(first + 1, last - 1)))
                notItems.insert(integersIn: first...last)
            case .table:
                wholes.append(Whole(kind: .table, lines: first...last, inner: Self.range(first + 2, last)))
            case .codeBlock:
                wholes.append(Whole(kind: .code, lines: first...last, inner: Self.codeLines(first, last, units: units, lines: lines)))
                notItems.insert(integersIn: first...last)
            case .rule:
                notItems.insert(integersIn: first...last)
            default:
                break
            }
        }
        self.wholes = wholes
        self.notItems = notItems
        let length = units.count
        let lines = lines
        let fits = { (fold: FoldRanges.Fold) in fold.body.length > 0 && NSMaxRange(fold.body) <= length }
        self.folded = folded.filter(fits)
        self.kept = kept.filter(fits)
        folds = self.folded.map { fold in
            FoldSpan(header: Self.line(at: fold.header.location, in: lines), body: Self.line(at: fold.body.location, in: lines)...Self.line(at: NSMaxRange(fold.body) - 1, in: lines))
        }
        let all = self.folded + self.kept
        foldsNow = all.isEmpty ? nil : FoldLines(text: string, blocks: blocks, readsItems: all.contains { $0.kind == .listItem })
    }

    /// Each line with its line break, and where its text ends, broken at LF, CR and CRLF.
    static func lines(of units: [UInt16]) -> (lines: [NSRange], contentEnds: [Int]) {
        var lines: [NSRange] = []
        var contentEnds: [Int] = []
        var start = 0
        var index = 0
        while index < units.count {
            let unit = units[index]
            guard unit == lineFeed || unit == carriageReturn else {
                index += 1
                continue
            }
            contentEnds.append(index)
            index += unit == carriageReturn && index + 1 < units.count && units[index + 1] == lineFeed ? 2 : 1
            lines.append(NSRange(location: start, length: index - start))
            start = index
        }
        lines.append(NSRange(location: start, length: units.count - start))
        contentEnds.append(units.count)
        return (lines, contentEnds)
    }

    // MARK: Moving

    func move(_ direction: BlockMoves.Direction, selection: NSRange) -> BlockMoves.Move? {
        guard NSMaxRange(selection) <= units.count else { return nil }
        let selected = selectedLines(selection)
        // Code, table rows or YAML lines move among themselves and stop at the edge of their block.
        if let inner = wholes.lazy.compactMap(\.inner).first(where: { $0.encloses(selected) }) {
            let next = direction == .up ? selected.lowerBound - 1 : selected.upperBound + 1
            guard inner.contains(next) else { return nil }
            return trade(selected, with: next...next, moving: direction, selection: selection, keepsNumbers: false).flatMap(checked)
        }
        guard let unit = whole(selected, bringsNestedLines: true) else { return nil }
        if let level = foldedHeadingLevel(on: unit.lowerBound) {
            return moveSection(unit, level: level, moving: direction, selection: selection)
        }
        guard shape(of: unit.lowerBound).isItem else {
            return tradeWithNextLine(unit, moving: direction, selection: selection)
        }
        switch neighbor(of: unit, direction: direction) {
        case .sibling(let sibling):
            guard let sibling = whole(sibling, bringsNestedLines: false, around: unit), !sibling.overlaps(unit) else { return nil }
            return trade(unit, with: sibling, moving: direction, selection: selection, keepsNumbers: true).flatMap(checked)
        case .shallower(let line):
            return direction == .up
                ? moveBeforeParent(unit, parent: line, selection: selection)
                : moveIntoNextItem(unit, item: line, selection: selection)
        case .paragraph:
            return tradeWithNextLine(unit, moving: direction, selection: selection)
        case .none:
            return nil
        }
    }

    /// The lines of `unit` swap with the line above or below them, or with the whole folded fold, table or code block
    /// that line is part of. A blank line under a table goes with the table.
    private func tradeWithNextLine(_ unit: ClosedRange<Int>, moving direction: BlockMoves.Direction, selection: NSRange) -> BlockMoves.Move? {
        let next = direction == .up ? unit.lowerBound - 1 : unit.upperBound + 1
        var bounds = 0..<lines.count
        let endsWithFold = endsWithFoldedBlock(unit)
        if endsWithFold {
            let parent = parent(of: unit)
            bounds = parent.lines
            guard bounds.contains(next) else { return nil }
            if let move = passBlock(unit, moving: direction, within: parent, selection: selection) {
                return move
            }
        }
        guard lines.indices.contains(next) else { return nil }
        let tableAbove = direction == .up && shape(of: next).isBlank ? table(endingOn: next - 1) : nil
        guard let neighbor = whole((tableAbove?.lowerBound ?? next)...next, bringsNestedLines: false, around: unit), !neighbor.overlaps(unit),
              bounds.contains(neighbor.lowerBound), bounds.contains(neighbor.upperBound) else {
            return nil
        }
        return jump(unit, past: neighbor, moving: direction, selection: selection, within: bounds, keepsBlocksApart: endsWithFold)
    }

    /// The lines of the quote or callout that holds `unit`, below a callout's title, and how many quote marks its own
    /// lines start with. A folded callout nested in another one moves only among these, so it never leaves its parent.
    /// The whole note, with no quote marks, for lines outside quotes.
    private func parent(of unit: ClosedRange<Int>) -> (lines: Range<Int>, quotes: Int) {
        var parent = (lines: 0..<lines.count, quotes: 0)
        for block in blocks where NSMaxRange(block.range) <= units.count {
            let isCallout: Bool
            switch block.kind {
            case .callout: isCallout = true
            case .quote: isCallout = false
            default: continue
            }
            let first = line(at: block.range.location)
            let last = line(at: max(block.range.location, NSMaxRange(block.range) - 1))
            let inside = (isCallout ? first + 1 : first)..<last + 1
            guard inside.lowerBound <= unit.lowerBound, unit.upperBound < inside.upperBound, inside.count < parent.lines.count else { continue }
            parent = (inside, shape(of: first).quotes)
        }
        return parent
    }

    /// `unit`, which ends with a folded list item or callout, trades places with the next block, as a list item, a
    /// heading, a paragraph or a table, and the blank lines between the two stay put. Right next to a paragraph, the
    /// paragraph would continue the fold's last line, so the block takes the blank lines past the paragraph along
    /// instead. Nil when neither keeps the folds.
    private func passBlock(
        _ unit: ClosedRange<Int>, moving direction: BlockMoves.Direction, within parent: (lines: Range<Int>, quotes: Int), selection: NSRange
    ) -> BlockMoves.Move? {
        let step = direction == .up ? -1 : 1
        let bounds = parent.lines
        var line = (direction == .up ? unit.lowerBound : unit.upperBound) + step
        while bounds.contains(line), shape(of: line).isBlank {
            line += step
        }
        let within = direction == .up ? bounds.lowerBound..<unit.lowerBound : unit.upperBound + 1..<bounds.upperBound
        guard bounds.contains(line), let touching = blocks(touching: line, within: within, quotes: parent.quotes),
              let nearest = direction == .up ? touching.last : touching.first,
              let grown = whole(nearest, bringsNestedLines: false, around: unit), !grown.overlaps(unit),
              let first = firstFilledLine(in: grown.lowerBound..<grown.upperBound + 1),
              let last = lastFilledLine(in: grown.lowerBound..<grown.upperBound + 1) else { return nil }
        let block = first...last
        var withBlanks = block
        while case let next = (direction == .up ? withBlanks.lowerBound : withBlanks.upperBound) + step,
              bounds.contains(next), shape(of: next).isBlank {
            withBlanks = direction == .up ? next...withBlanks.upperBound : withBlanks.lowerBound...next
        }
        for neighbor in [block, withBlanks] {
            if let candidate = trade(unit, with: neighbor, moving: direction, selection: selection, keepsNumbers: false),
               keepsBlocksApart(candidate), let move = checked(candidate) {
                return move
            }
        }
        return nil
    }

    /// Whether every line that starts a block still starts one after `candidate`, so no paragraph it moves past runs
    /// on from a list item, a callout or a paragraph that ends up right above it.
    private func keepsBlocksApart(_ candidate: Candidate) -> Bool {
        let newText = TextEdit.applying(candidate.edits, to: text as String)
        let newLines = Self.lines(of: Array(newText.utf16)).lines
        let startsAfter = Self.blockStarts(in: newText, blocks: LivePreview.analyze(newText).blocks, lines: newLines)
        return Self.blockStarts(in: text as String, blocks: blocks, lines: lines).allSatisfy { line in
            guard let moved = location(of: lines[line].location, after: candidate) else { return true }
            return startsAfter.contains(Self.line(at: moved, in: newLines))
        }
    }

    /// The lines a block starts on, as the parser reads them, and the line under each callout's title, which the
    /// parser reads as part of the title's paragraph.
    private static func blockStarts(in text: String, blocks: [LivePreview.Block], lines: [NSRange]) -> IndexSet {
        var starts = IndexSet()
        func visit(_ markup: Markup) {
            if markup is BlockMarkup, !(markup is Document), let line = markup.range?.lowerBound.line {
                starts.insert(line - 1)
            }
            markup.children.forEach(visit)
        }
        visit(ParsedNote(text).document)
        for block in blocks where NSMaxRange(block.range) <= (text as NSString).length {
            guard case .callout = block.kind else { continue }
            let title = line(at: block.range.location, in: lines)
            if title + 1 < lines.count, lines[title + 1].location < NSMaxRange(block.range) {
                starts.insert(title + 1)
            }
        }
        return starts
    }

    /// The blocks of the lines around `line`, up to the blank lines above and below them or the edges of `bounds`: each
    /// list item with the lines nested under it, each heading, quote, table or code block, and each paragraph. Inside
    /// a quote whose lines start with `quotes` quote marks, only lines with more are a quote. Nil when they reach the
    /// frontmatter.
    private func blocks(touching line: Int, within bounds: Range<Int>, quotes: Int) -> [ClosedRange<Int>]? {
        var first = line
        while first > bounds.lowerBound, !shape(of: first - 1).isBlank {
            first -= 1
        }
        var last = line
        while last + 1 < bounds.upperBound, !shape(of: last + 1).isBlank {
            last += 1
        }
        let headings = Set(blocks.compactMap { block -> Int? in
            if case .heading = block.kind { Self.line(at: block.range.location, in: lines) } else { nil }
        })
        var found: [ClosedRange<Int>] = []
        var start = first
        while start <= last {
            guard !isFrontmatter(start) else { return nil }
            let startShape = shape(of: start)
            var end = start
            if let whole = wholes.first(where: { $0.lines.contains(start) }) {
                end = whole.lines.upperBound
            } else if startShape.isItem {
                end = listBlock(start).upperBound
            } else if !headings.contains(start) {
                // A paragraph or a quote runs on until a line that starts another block.
                while end + 1 <= last, case let next = shape(of: end + 1), !next.isItem, !headings.contains(end + 1),
                      (next.quotes > quotes) == (startShape.quotes > quotes), !wholes.contains(where: { $0.lines.contains(end + 1) }) {
                    end += 1
                }
            }
            end = min(max(end, start), last)
            found.append(start...end)
            start = end + 1
        }
        return found
    }

    /// Whether `unit` ends with the last line of a folded list item or callout, which a paragraph right under it
    /// would continue.
    private func endsWithFoldedBlock(_ unit: ClosedRange<Int>) -> Bool {
        zip(folded, folds).contains { fold, span in
            unit.contains(span.header) && span.body.upperBound == unit.upperBound && (fold.kind == .listItem || fold.isCallout)
        }
    }

    /// `unit` trades places with `neighbor`. When `unit` would land in a folded fold, `neighbor` takes the next line
    /// past it as well, and so on, until `unit` lands where every fold keeps its lines: under the heading that ends
    /// the section, or above the section's heading. A folded heading moving down that would take in the lines after
    /// it goes on to the next heading of its level or a higher one. Nil when no such place comes before the edge of
    /// the note or the frontmatter, or within a few tries, since each one reads the whole note again. `neighbor` stays
    /// within `bounds`, and with `keepsBlocksApart`, a place where a paragraph would run on from the line above it fails.
    private func jump(
        _ unit: ClosedRange<Int>, past neighbor: ClosedRange<Int>, moving direction: BlockMoves.Direction, selection: NSRange,
        within bounds: Range<Int>? = nil, keepsBlocksApart keepsBlocks: Bool = false
    ) -> BlockMoves.Move? {
        let bounds = bounds ?? 0..<lines.count
        var neighbor = neighbor
        for _ in 0..<16 {
            guard let candidate = trade(unit, with: neighbor, moving: direction, selection: selection, keepsNumbers: false) else { return nil }
            var next = direction == .up ? neighbor.lowerBound - 1 : neighbor.upperBound + 1
            switch check(candidate) {
            case .move(let move):
                return !keepsBlocks || keepsBlocksApart(candidate) ? move : nil
            case .fails:
                return nil
            case .landsInFold:
                break
            case .takesLinesBelow(let level):
                let end = sections().first { $0.heading.lowerBound > neighbor.upperBound && $0.level <= level }?.heading.lowerBound ?? lines.count
                guard let last = lastFilledLine(in: neighbor.upperBound + 1..<end) else { return nil }
                next = last
            }
            guard lines.indices.contains(next),
                  let grown = whole(min(next, neighbor.lowerBound)...max(next, neighbor.upperBound), bringsNestedLines: false, around: unit),
                  !grown.overlaps(unit), bounds.contains(grown.lowerBound), bounds.contains(grown.upperBound) else { return nil }
            neighbor = grown
        }
        return nil
    }

    /// `unit` and `other` swap places and the lines between them stay put. The lines `unit` moves past keep their
    /// text, apart from numbers and the indent under them: `unit` is inserted on their other side and removed from
    /// its old place. Nil when a line would end up right under a table, where it would become a row.
    private func trade(
        _ unit: ClosedRange<Int>, with other: ClosedRange<Int>, moving direction: BlockMoves.Direction, selection: NSRange, keepsNumbers: Bool
    ) -> Candidate? {
        let (upper, lower) = direction == .up ? (other, unit) : (unit, other)
        let upperRange = span(upper)
        let lowerRange = span(lower)
        let gap = NSRange(location: NSMaxRange(upperRange), length: lowerRange.location - NSMaxRange(upperRange))
        // A table takes the blank line under it along, so `lower` can only end on a table that ends the note.
        if gap.length == 0, let endingTable = table(endingOn: lower.upperBound), !endingTable.encloses(upper), !shape(of: upper.lowerBound).isBlank {
            return nil
        }
        // The upper lines end in a line break because the lower ones follow them. When the lower ones end the note
        // without a break, whichever lines end up last hand theirs to the lines above.
        let upperBreak = breakText(of: upper.upperBound)
        let breakLength = upperBreak.utf16.count
        let lowerHasBreak = hasBreak(lower.upperBound)
        // Each numbered item takes the number of the place it moves to.
        let numbering = keepsNumbers ? renumbering(upper, lower) : nil
        var (upperText, upperShifts) = edited(upperRange, with: numbering?.upper ?? [])
        var (lowerText, lowerShifts) = edited(lowerRange, with: numbering?.lower ?? [])
        if !lowerHasBreak {
            upperText = String(upperText.utf16.dropLast(breakLength))!
            lowerText += upperBreak
        }

        var edits: [TextEdit] = []
        switch direction {
        case .up:
            edits.append(TextEdit(range: NSRange(location: upperRange.location, length: 0), replacement: lowerText + substring(gap)))
            edits += numbering?.upper ?? []
            let removedFrom = lowerHasBreak ? gap.location : gap.location - breakLength
            edits.append(TextEdit(range: NSRange(location: removedFrom, length: NSMaxRange(lowerRange) - removedFrom), replacement: ""))
        case .down:
            edits.append(TextEdit(range: NSRange(location: upperRange.location, length: lowerRange.location - upperRange.location), replacement: ""))
            edits += numbering?.lower ?? []
            let leadingBreak = lowerHasBreak ? "" : upperBreak
            edits.append(TextEdit(range: NSRange(location: NSMaxRange(lowerRange), length: 0), replacement: leadingBreak + substring(gap) + upperText))
        }

        // Afterwards the lower lines come first, then the gap, then the upper lines.
        let lowerPlace = Relocation(from: lowerRange, to: upperRange.location, length: lowerText.utf16.count, shifts: lowerShifts)
        let upperStart = upperRange.location + lowerText.utf16.count + gap.length
        let upperPlace = Relocation(from: upperRange, to: upperStart, length: upperText.utf16.count, shifts: upperShifts)
        let gapPlace = Relocation(from: gap, to: upperRange.location + lowerText.utf16.count, length: gap.length, shifts: [])
        let moving = direction == .up ? lowerPlace : upperPlace
        return Candidate(edits: edits, selection: moving.map(selection), places: [lowerPlace, upperPlace, gapPlace], moving: moving)
    }

    /// A first child moving up goes right before its parent, so it becomes the last child of the item before the
    /// parent, as in Obsidian. It stays put when there's no such item, or when that item is folded, since the child
    /// would join its hidden lines. The child goes as deep as the new parent's text. Its next sibling takes its
    /// number.
    private func moveBeforeParent(_ unit: ClosedRange<Int>, parent: Int, selection: NSRange) -> BlockMoves.Move? {
        guard case .sibling(let previous) = neighbor(of: parent...parent, direction: .up), !isFolded(previous.lowerBound) else { return nil }
        let unitRange = span(unit)
        let target = lines[parent].location
        let (movingText, shifts) = edited(unitRange, with: reparenting(unit, from: parent, to: previous.lowerBound))
        // When the last line has no break, the break before it goes along.
        let lineBreak = hasBreak(unit.upperBound) ? "" : breakText(of: unit.lowerBound - 1)
        var edits = [TextEdit(range: NSRange(location: target, length: 0), replacement: movingText + lineBreak)]
        let removedFrom = unitRange.location - lineBreak.utf16.count
        edits.append(TextEdit(range: NSRange(location: removedFrom, length: NSMaxRange(unitRange) - removedFrom), replacement: ""))
        if case .sibling(let next) = neighbor(of: unit, direction: .down), let number = shape(of: unit.lowerBound).number, shape(of: next.lowerBound).number != nil {
            edits += shifting(next.lowerBound, number: substring(number))
        }
        let place = Relocation(from: unitRange, to: target, length: movingText.utf16.count + lineBreak.utf16.count, shifts: shifts)
        return checked(Candidate(edits: edits, selection: place.map(selection), places: [place]))
    }

    /// A last child moving down becomes the first child of the next item at its parent's level: before that item's
    /// first child, or after its lines when it has none, as in Obsidian. It stays put when that item is folded. It goes
    /// as deep as the new parent's text, and a numbered child takes the number of the child it goes before, or 1.
    private func moveIntoNextItem(_ unit: ClosedRange<Int>, item: Int, selection: NSRange) -> BlockMoves.Move? {
        guard let parent = parent(of: unit.lowerBound), areSiblings(parent, item), !isFolded(item) else { return nil }
        let itemLines = listBlock(item)
        let quotes = shape(of: item).quotes
        let firstChild = itemLines.dropFirst().first { shape(of: $0).isItem && shape(of: $0).quotes == quotes }
        let unitRange = span(unit)
        let newNumber = firstChild.map { child in shape(of: child).number.map(substring) } ?? "1"
        var (movingText, shifts) = edited(unitRange, with: reparenting(unit, from: parent, to: item, number: newNumber))
        let target = firstChild.map { lines[$0].location } ?? NSMaxRange(lines[itemLines.upperBound])
        var lineBreak = ""
        if firstChild == nil, !hasBreak(itemLines.upperBound) {
            // The note ends on the item's last line, so the moving lines' break goes before them.
            lineBreak = breakText(of: unit.upperBound)
            movingText = String(movingText.utf16.dropLast(lineBreak.utf16.count))!
        }
        let edits = [
            TextEdit(range: unitRange, replacement: ""),
            TextEdit(range: NSRange(location: target, length: 0), replacement: lineBreak + movingText),
        ]
        let destination = target - unitRange.length + lineBreak.utf16.count
        let place = Relocation(from: unitRange, to: destination, length: movingText.utf16.count, shifts: shifts)
        return checked(Candidate(edits: edits, selection: place.map(selection), places: [place]))
    }

    // MARK: Folds

    /// The move `candidate` makes, or nil when a fold would hide other lines (see `check`).
    private func checked(_ candidate: Candidate) -> BlockMoves.Move? {
        if case .move(let move) = check(candidate) { move } else { nil }
    }

    /// Whether every fold, and every copy of one, hides the same lines after `candidate`. Reading view and the editor
    /// after a switch fold a heading's whole section, and what a list item holds, since folds are kept by the line
    /// they start on, so no line may join those. Kept folds the move takes apart unfold instead, apart from a callout its
    /// sign folds.
    private func check(_ candidate: Candidate) -> Check {
        let change = TextChange(edits: candidate.edits, selection: candidate.selection)
        guard let foldsNow else {
            return .move(BlockMoves.Move(change: change, foldsBefore: [], foldsAfter: []))
        }
        let newText = TextEdit.applying(candidate.edits, to: text as String)
        let after = FoldLines(text: newText, blocks: LivePreview.analyze(newText).blocks, readsItems: foldsNow.readsItems)
        // Where each line goes, and where Duplicate Line puts its copy.
        let moves = { (line: Int) in location(of: lines[line].location, after: candidate).map(after.line(at:)) }
        let copies = { (line: Int) -> Int? in
            guard let copy = candidate.copy, NSLocationInRange(lines[line].location, copy.from) else { return nil }
            return after.line(at: copy.map(lines[line].location))
        }
        var foldsAfter: [FoldRanges.Fold] = []
        var copied: [FoldRanges.Fold] = []
        var broken: Check?
        for (index, fold) in (folded + kept).enumerated() {
            let isKept = index >= folded.count
            let hides = foldsNow.hidden(by: fold)
            switch follow(fold, hiding: hides, isKept: isKept, to: location(of: fold.header.location, after: candidate), in: after, moving: moves, copying: copies) {
            case .kept(let moved):
                foldsAfter.append(moved)
            case .lost(let hidden, _) where !isKept:
                let failure = whyBroken(fold, hiding: hidden, in: after, by: candidate)
                guard case .fails = failure else {
                    broken = broken ?? failure
                    continue
                }
                return .fails
            case .lost(_, let takesIn) where takesIn && fold.kind == .callout(startsFolded: true):
                // A callout folded by its sign folds again when the note opens, so it can't unfold here.
                return .fails
            case .lost:
                break
            }
            if let copy = candidate.copy, NSLocationInRange(fold.header.location, copy.from) {
                switch follow(fold, hiding: hides, isKept: isKept, to: copy.map(fold.header.location), in: after, moving: copies, copying: { _ in nil }) {
                case .kept(let fold): copied.append(fold)
                case .lost: if !isKept { return .fails }
                }
            }
        }
        if let broken {
            return broken
        }
        return .move(BlockMoves.Move(change: change, foldsBefore: folded + kept, foldsAfter: foldsAfter + copied))
    }

    /// A fold after a move, or the lines it would hide when the move takes it apart, and whether those take in a line
    /// it didn't hide.
    private enum Followed {
        case kept(FoldRanges.Fold)
        case lost(hiding: IndexSet, takesIn: Bool)
    }

    /// `fold`, which hides `hides`, with its first line at `header` after the edits, which put each line where
    /// `moving` says and a copy of it where `copying` says. The lines the editor hides stay hidden, a copy of one
    /// that lands among them included, and no other line joins what the fold hides after a view switch or a reopen.
    /// A fold the editor `isKept` in sight may also hide fewer lines.
    private func follow(
        _ fold: FoldRanges.Fold, hiding hides: FoldLines.Hidden, isKept: Bool, to header: Int?, in after: FoldLines,
        moving: (Int) -> Int?, copying: (Int) -> Int?
    ) -> Followed {
        guard let header else { return .lost(hiding: [], takesIn: false) }
        let natural = after.fold(like: fold, at: header)
        let section = after.lines(of: natural?.body)
        let reading = fold.kind == .listItem ? after.readingLines(ofItemAt: header) : IndexSet()
        func map(_ lines: IndexSet) -> IndexSet? {
            var mapped = IndexSet()
            for line in lines {
                guard let new = moving(line) else { return nil }
                mapped.insert(new)
            }
            return mapped
        }
        func copies(_ lines: IndexSet) -> IndexSet {
            IndexSet(lines.compactMap(copying) as [Int])
        }
        guard let editor = map(hides.editor), let wasSection = map(hides.section), let wasReading = map(hides.reading),
              let outside = map(hides.editor.subtracting(hides.section)) else { return .lost(hiding: section.union(reading), takesIn: true) }
        let takesIn = !wasSection.union(copies(hides.section)).isSuperset(of: section)
            || !wasReading.union(copies(hides.reading)).isSuperset(of: reading)
        let lost = Followed.lost(hiding: section.union(reading), takesIn: takesIn)
        // In sight, a fold that only loses lines can go on folding what's left.
        if isKept, !takesIn, let natural {
            return .kept(natural)
        }
        let hidesNow = editor.union(copies(hides.editor).intersection(section))
        guard section.union(outside).isSuperset(of: hidesNow), !takesIn else { return lost }
        if let natural, section == hidesNow {
            return .kept(natural)
        }
        // A fold that hides less than its section, as after typing under it, goes on hiding just its own lines.
        guard let first = hidesNow.first, let last = hidesNow.last, hidesNow.count == last - first + 1 else { return lost }
        let body = NSRange(location: after.lines[first].location, length: NSMaxRange(after.lines[last]) - after.lines[first].location)
        return .kept(FoldRanges.Fold(kind: natural?.kind ?? fold.kind, header: after.lines[after.line(at: header)], body: body))
    }

    /// Whether a place further on can keep `fold` over its lines, when `candidate` makes it hide `hidden`.
    private func whyBroken(_ fold: FoldRanges.Fold, hiding hidden: IndexSet, in after: FoldLines, by candidate: Candidate) -> Check {
        guard let moving = candidate.moving else { return .fails }
        let carried = NSLocationInRange(fold.header.location, moving.from)
        if !carried, !hidden.intersection(after.lines(of: NSRange(location: moving.to, length: moving.length))).isEmpty {
            return .landsInFold
        }
        // Going down, a carried heading can still get past the lines it took in. Going up, it only takes in more.
        if carried, case .heading(let level) = fold.kind, moving.to > moving.from.location {
            return .takesLinesBelow(level: level)
        }
        return .fails
    }

    /// Where the line starting at `location` starts after `candidate`'s edits. Text inserted where it starts goes
    /// before it. Nil for a line the edits take out without putting it back.
    private func location(of location: Int, after candidate: Candidate) -> Int? {
        if let place = candidate.places.first(where: { NSLocationInRange(location, $0.from) }) {
            return place.map(location)
        }
        var shift = 0
        for edit in candidate.edits where edit.range.location < location || (edit.range.length == 0 && edit.range.location == location) {
            guard NSMaxRange(edit.range) <= location else { return nil }
            shift += (edit.replacement as NSString).length - edit.range.length
        }
        return location + shift
    }

    // MARK: Sections

    /// A heading's lines, and the last line of its section that isn't blank.
    struct Section {
        let level: Int
        let heading: ClosedRange<Int>
        let lastLine: Int
    }

    /// The level of the heading folded on `line`, if there is one.
    private func foldedHeadingLevel(on line: Int) -> Int? {
        for fold in folded where fold.header.location == lines[line].location {
            if case .heading(let level) = fold.kind { return level }
        }
        return nil
    }

    /// A folded heading moves with its section past the whole section next to it, as Notion moves a collapsed block,
    /// so that a heading of its level or a higher one still ends its section. Down, it jumps the next heading of its
    /// level or a higher one with that heading's section. Up, it jumps everything from the previous heading of its
    /// level or a higher one down to it, or the lines above it when no such heading comes before it. When other lines
    /// follow it, as under a fold that hides less than its section, it jumps them up to the next heading of its level
    /// or a higher one. The blank lines between stay put.
    private func moveSection(_ unit: ClosedRange<Int>, level: Int, moving direction: BlockMoves.Direction, selection: NSRange) -> BlockMoves.Move? {
        let sections = sections()
        let neighbor: ClosedRange<Int>?
        switch direction {
        case .down:
            guard let next = firstFilledLine(in: unit.upperBound + 1..<lines.count) else { return nil }
            if let section = sections.first(where: { $0.heading.lowerBound == next }), section.level <= level {
                neighbor = next...section.lastLine
            } else {
                let end = sections.first { $0.heading.lowerBound > next && $0.level <= level }?.heading.lowerBound ?? lines.count
                neighbor = lastFilledLine(in: next..<end).map { next...$0 }
            }
        case .up:
            let start = sections.last { $0.heading.lowerBound < unit.lowerBound && $0.level <= level }?.heading.lowerBound
            let above = (start ?? firstLineBelowFrontmatter)..<unit.lowerBound
            if let first = firstFilledLine(in: above), let last = lastFilledLine(in: above) {
                neighbor = first...last
            } else {
                neighbor = nil
            }
        }
        guard let neighbor, let other = whole(neighbor, bringsNestedLines: false, around: unit), !other.overlaps(unit) else { return nil }
        return jump(unit, past: other, moving: direction, selection: selection)
    }

    /// The note's sections, as `FoldRanges` finds them.
    private func sections() -> [Section] {
        FoldRanges.sections(in: text, blocks: blocks).map { section in
            let heading = line(at: section.heading.location)...line(at: max(section.heading.location, NSMaxRange(section.heading) - 1))
            let end = section.end < units.count ? line(at: section.end) : lines.count
            return Section(level: section.level, heading: heading, lastLine: lastFilledLine(in: heading.lowerBound..<end) ?? heading.upperBound)
        }
    }

    private var firstLineBelowFrontmatter: Int {
        wholes.first { $0.kind == .frontmatter }.map { $0.lines.upperBound + 1 } ?? 0
    }

    /// Whether `line` holds more than spaces and tabs.
    private func isFilled(_ line: Int) -> Bool {
        (lines[line].location..<contentEnds[line]).contains { units[$0] != Self.space && units[$0] != Self.tab }
    }

    private func firstFilledLine(in range: Range<Int>) -> Int? {
        range.first(where: isFilled)
    }

    private func lastFilledLine(in range: Range<Int>) -> Int? {
        range.last(where: isFilled)
    }

    // MARK: Duplicating

    func duplicate(selection: NSRange) -> BlockMoves.Move? {
        let selected = selectedLines(selection)
        let unit: ClosedRange<Int>
        if wholes.contains(where: { $0.inner?.encloses(selected) == true }) {
            unit = selected
        } else {
            guard let whole = whole(selected, bringsNestedLines: true) else { return nil }
            unit = whole
        }
        let unitRange = span(unit)
        let end = NSMaxRange(unitRange)
        // The note's last line has no break, so the copy gets one in front, like the line above. A whole table there
        // also gets a blank line, or the copy would join it, and so does a folded callout anywhere, whose copy has to
        // be a callout of its own to fold. A row's copy stays in its table.
        let lineStyle = hasBreak(unit.upperBound) ? breakText(of: unit.upperBound) : unit.upperBound > 0 ? breakText(of: unit.upperBound - 1) : "\n"
        var lineBreak = hasBreak(unit.upperBound) ? "" : lineStyle
        let copiesTable = table(endingOn: unit.upperBound).map(unit.encloses) == true
        if (!lineBreak.isEmpty && copiesTable) || endsWithFoldedCallout(unit) {
            lineBreak += lineStyle
        }
        let copy = Relocation(from: unitRange, to: end + lineBreak.utf16.count, length: unitRange.length, shifts: [])
        let edit = TextEdit(range: NSRange(location: end, length: 0), replacement: lineBreak + substring(unitRange))
        return checked(Candidate(edits: [edit], selection: copy.map(selection), places: [], copy: copy))
    }

    /// Whether `unit` ends with the last line of a folded callout outside other quotes.
    private func endsWithFoldedCallout(_ unit: ClosedRange<Int>) -> Bool {
        zip(folded, folds).contains { fold, span in
            fold.isCallout && unit.contains(span.header) && span.body.upperBound == unit.upperBound && shape(of: span.header).quotes == 1
        }
    }

    // MARK: Units

    /// The lines the selection touches. A selection that ends where a line starts leaves that line out.
    private func selectedLines(_ selection: NSRange) -> ClosedRange<Int> {
        let first = line(at: selection.location)
        var last = line(at: NSMaxRange(selection))
        if selection.length > 0, last > first, lines[last].location == NSMaxRange(selection) {
            last -= 1
        }
        return first...last
    }

    /// `range` grown to whole code blocks, tables and folded folds, and with `bringsNestedLines`, to the lines nested
    /// under each list item in it. A table at its end brings the blank line under it, since a line right under a table
    /// is one of its rows. Folds around `unit`, whose lines move inside them, stay out. Nil when it reaches the
    /// frontmatter, which never moves.
    private func whole(_ range: ClosedRange<Int>, bringsNestedLines: Bool, around unit: ClosedRange<Int>? = nil) -> ClosedRange<Int>? {
        var lower = range.lowerBound
        var upper = range.upperBound
        var grew = true
        while grew {
            grew = false
            func take(_ other: ClosedRange<Int>) {
                guard other.overlaps(lower...upper), other.lowerBound < lower || other.upperBound > upper else { return }
                lower = min(lower, other.lowerBound)
                upper = max(upper, other.upperBound)
                grew = true
            }
            for whole in wholes where whole.lines.overlaps(lower...upper) {
                guard whole.kind != .frontmatter else { return nil }
                take(whole.lines)
            }
            // A line typed between a folded heading and the lines it hides moves on its own.
            for fold in folds where fold.touches(lower...upper) && unit.map(fold.lines.encloses) != true {
                take(fold.lines)
            }
            if bringsNestedLines {
                for line in lower...upper where shape(of: line).isItem {
                    take(listBlock(line))
                }
            }
        }
        if table(endingOn: upper) != nil, upper + 1 < lines.count, shape(of: upper + 1).isBlank {
            upper += 1
        }
        return lower...upper
    }

    /// The lines of the table whose last row is `line`.
    private func table(endingOn line: Int) -> ClosedRange<Int>? {
        wholes.first { $0.kind == .table && $0.lines.upperBound == line }?.lines
    }

    /// The list item on `item` and the lines nested under it, up to the last one that isn't blank.
    private func listBlock(_ item: Int) -> ClosedRange<Int> {
        var end = item
        var line = item + 1
        while line < lines.count {
            if !shape(of: line).isBlank {
                guard isNested(line, under: item) else { break }
                end = line
            }
            line += 1
        }
        return item...end
    }

    /// Finds what's above or below a list item's lines at its level, skipping blank lines and deeper lines, as
    /// Obsidian does.
    private func neighbor(of unit: ClosedRange<Int>, direction: BlockMoves.Direction) -> Neighbor {
        let item = unit.lowerBound
        let quotes = shape(of: item).quotes
        let step = direction == .up ? -1 : 1
        var line = direction == .up ? unit.lowerBound - 1 : unit.upperBound + 1
        guard lines.indices.contains(line) else { return .none }
        while lines.indices.contains(line) {
            if isFrontmatter(line) {
                return .none
            }
            let next = shape(of: line)
            // Text indented under something, like the rest of an item's paragraph, is skipped too.
            let isIndentedText = !next.isItem && next.quotes >= quotes && column(of: line, afterQuotes: quotes) > 0
            // A sibling's child is skipped too, even when a narrower number, as 9 before 10, leaves it short of the
            // item's text.
            if next.isBlank || isNested(line, under: item) || isIndentedText
                || (next.isItem && parent(of: line).map { areSiblings($0, item) } == true) {
                line += step
                continue
            }
            guard next.isItem, next.quotes == quotes else {
                return next.isItem ? .none : .paragraph
            }
            // The parent's next item is shallower too, even when its wider number, as 10 after 9, puts its text past
            // the item's indent.
            let isShallower = isNested(item, under: line) || parent(of: item).map { areSiblings($0, line) } == true
            return isShallower ? .shallower(line: line) : .sibling(listBlock(line))
        }
        return .paragraph
    }

    /// The item `line` is nested under: the nearest item above that it's indented enough to belong to. Less indented
    /// text in between means it has none.
    private func parent(of line: Int) -> Int? {
        let lineShape = shape(of: line)
        var index = line - 1
        while index >= 0, !isFrontmatter(index) {
            let above = shape(of: index)
            if above.isItem, isNested(line, under: index) {
                return index
            }
            if !above.isBlank, !above.isItem, above.quotes <= lineShape.quotes, above.column < lineShape.column {
                return nil
            }
            index -= 1
        }
        return nil
    }

    /// Two items at the same level: neither is indented enough to nest under the other.
    private func areSiblings(_ first: Int, _ second: Int) -> Bool {
        shape(of: first).quotes == shape(of: second).quotes && !isNested(first, under: second) && !isNested(second, under: first)
    }

    /// Whether `line` is indented at least to the text of the list item on `item`, which is how CommonMark nests
    /// them. In a deeper quote, the column counts from the item's own quote marks.
    private func isNested(_ line: Int, under item: Int) -> Bool {
        let lineShape = shape(of: line)
        let itemShape = shape(of: item)
        guard let contentColumn = itemShape.contentColumn, !lineShape.isBlank else { return false }
        if lineShape.quotes == itemShape.quotes {
            return lineShape.column >= contentColumn
        }
        return lineShape.quotes > itemShape.quotes && column(of: line, afterQuotes: itemShape.quotes) >= contentColumn
    }

    /// Whether a folded fold starts on `line`.
    private func isFolded(_ line: Int) -> Bool {
        folds.contains { $0.header == line }
    }

    private func isFrontmatter(_ line: Int) -> Bool {
        wholes.contains { $0.kind == .frontmatter && $0.lines.contains(line) }
    }

    /// Edits that move the list items of `unit` at its first item's level from under `parent` to under `newParent`,
    /// as deep as `newParent`'s text, with the first one numbered `number` when it has a number.
    private func reparenting(_ unit: ClosedRange<Int>, from parent: Int, to newParent: Int, number: String? = nil) -> [TextEdit] {
        let newColumn = shape(of: newParent).contentColumn ?? 0
        let columns = newColumn - (shape(of: parent).contentColumn ?? 0)
        let items = unit.filter { shape(of: $0).isItem && areSiblings($0, unit.lowerBound) }
        return items.flatMap { shifting($0, by: columns, reaching: newColumn, number: $0 == unit.lowerBound ? number : nil) }
    }

    /// Edits that indent the list item on `item` `columns` further, or less when negative, give it `number` when it's
    /// numbered, and indent the lines nested under it as far as its text moves, so they stay nested. An item whose
    /// tabs already reach column `reaching` stays where it is.
    private func shifting(_ item: Int, by columns: Int = 0, reaching: Int? = nil, number: String? = nil) -> [TextEdit] {
        let itemShape = shape(of: item)
        let itemColumn = column(of: item, afterQuotes: itemShape.quotes)
        var (edits, textColumns) = indenting(item...item, by: columns, reaching: reaching ?? itemColumn + columns, afterQuotes: itemShape.quotes)
        if let number, let old = itemShape.number, substring(old) != number {
            edits.append(TextEdit(range: old, replacement: number))
            textColumns += number.utf16.count - old.length
        }
        let block = listBlock(item)
        if block.upperBound > item {
            let textColumn = (itemShape.contentColumn ?? 0) + textColumns
            edits += indenting(item + 1...block.upperBound, by: textColumns, reaching: textColumn, afterQuotes: itemShape.quotes).edits
        }
        return edits
    }

    /// Edits that indent each line of `range` that isn't blank `columns` further after its first `quotes` quote marks,
    /// or take out up to that many spaces when negative, and how far they indent. Lines indented with tabs alone stay
    /// put while the shallowest still reaches column `reaching`. Otherwise their tabs turn into spaces, so no line
    /// mixes the two.
    private func indenting(_ range: ClosedRange<Int>, by columns: Int, reaching: Int, afterQuotes quotes: Int) -> (edits: [TextEdit], columns: Int) {
        guard columns != 0 else { return ([], 0) }
        let filled = range.filter { !shape(of: $0).isBlank }
        let isTabbed = { (line: Int) in
            let indentation = self.indentation(of: line, afterQuotes: quotes)
            return !indentation.isEmpty && indentation.allSatisfy { self.units[$0] == Self.tab }
        }
        if columns > 0, filled.allSatisfy(isTabbed), let shallowest = filled.map({ column(of: $0, afterQuotes: quotes) }).min(), shallowest >= reaching {
            return ([], 0)
        }
        let edits = filled.compactMap { line -> TextEdit? in
            let indentation = indentation(of: line, afterQuotes: quotes)
            guard columns < 0 else {
                let hasTab = indentation.contains { units[$0] == Self.tab }
                let range = hasTab ? NSRange(location: indentation.lowerBound, length: indentation.count) : NSRange(location: indentation.upperBound, length: 0)
                let width = hasTab ? column(of: line, afterQuotes: quotes) + columns : columns
                return TextEdit(range: range, replacement: String(repeating: " ", count: width))
            }
            var start = indentation.upperBound
            while start > indentation.lowerBound, indentation.upperBound - start < -columns, units[start - 1] == Self.space {
                start -= 1
            }
            return start < indentation.upperBound ? TextEdit(range: NSRange(location: start, length: indentation.upperBound - start), replacement: "") : nil
        }
        return (edits, columns)
    }

    /// Edits that give the numbered items at the level of `upper`'s first item the numbers in the order they stood,
    /// for a trade that puts the lower lines first: the lower items take the first numbers, the upper ones the rest.
    /// When some of them aren't numbered, only the first lines of `upper` and `lower` trade numbers. Nil when either
    /// of those isn't numbered.
    private func renumbering(_ upper: ClosedRange<Int>, _ lower: ClosedRange<Int>) -> (upper: [TextEdit], lower: [TextEdit])? {
        let upperItems = upper.filter { shape(of: $0).isItem && areSiblings($0, upper.lowerBound) }
        let lowerItems = lower.filter { shape(of: $0).isItem && areSiblings($0, upper.lowerBound) }
        let numbers = (upperItems + lowerItems).compactMap { shape(of: $0).number }
        guard numbers.count == upperItems.count + lowerItems.count else {
            guard let first = shape(of: upper.lowerBound).number, let second = shape(of: lower.lowerBound).number else { return nil }
            return (shifting(upper.lowerBound, number: substring(second)), shifting(lower.lowerBound, number: substring(first)))
        }
        func renumbered(_ items: [Int], to newNumbers: ArraySlice<NSRange>) -> [TextEdit] {
            zip(items, newNumbers).flatMap { item, number in shifting(item, number: substring(number)) }
        }
        return (renumbered(upperItems, to: numbers.suffix(upperItems.count)), renumbered(lowerItems, to: numbers.prefix(lowerItems.count)))
    }

    /// The text of `range` with `edits`, which fall inside it, made, and how far each one shifts the text after it.
    private func edited(_ range: NSRange, with edits: [TextEdit]) -> (text: String, shifts: [Shift]) {
        let inside = edits.map { TextEdit(range: NSRange(location: $0.range.location - range.location, length: $0.range.length), replacement: $0.replacement) }
        let shifts = inside.map { Shift(after: NSMaxRange($0.range), by: ($0.replacement as NSString).length - $0.range.length) }
        return (TextEdit.applying(inside, to: substring(range)), shifts)
    }

    // MARK: Lines

    /// The line that holds `location`. The end of a line's break is where the next one starts.
    private func line(at location: Int) -> Int {
        Self.line(at: location, in: lines)
    }

    static func line(at location: Int, in lines: [NSRange]) -> Int {
        var low = 0
        var high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].location <= location {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// The lines from `lower` through `upper`, with the last one's line break.
    private func span(_ range: ClosedRange<Int>) -> NSRange {
        let start = lines[range.lowerBound].location
        return NSRange(location: start, length: NSMaxRange(lines[range.upperBound]) - start)
    }

    private func hasBreak(_ line: Int) -> Bool {
        NSMaxRange(lines[line]) > contentEnds[line]
    }

    private func breakText(of line: Int) -> String {
        text.substring(with: NSRange(location: contentEnds[line], length: NSMaxRange(lines[line]) - contentEnds[line]))
    }

    private func substring(_ range: NSRange) -> String {
        text.substring(with: range)
    }

    private static func range(_ lower: Int, _ upper: Int) -> ClosedRange<Int>? {
        lower <= upper ? lower...upper : nil
    }

    /// A fenced code block's lines between its fences, or an indented one's every line.
    private static func codeLines(_ first: Int, _ last: Int, units: [UInt16], lines: [NSRange]) -> ClosedRange<Int>? {
        func isFence(_ line: Int) -> Bool {
            var index = lines[line].location
            let end = NSMaxRange(lines[line])
            while index < end, units[index] == space || units[index] == tab || units[index] == greaterThan {
                index += 1
            }
            guard index + 2 < end else { return false }
            let character = units[index]
            return (character == backtick || character == tilde) && units[index + 1] == character && units[index + 2] == character
        }
        guard isFence(first) else { return first...last }
        return range(first + 1, last > first && isFence(last) ? last - 1 : last)
    }

    // MARK: Shapes

    /// How the line starts: its quote marks, indentation and list marker, as Obsidian reads them to move list items.
    func shape(of line: Int) -> Shape {
        let start = lines[line].location
        let end = contentEnds[line]
        var shape = Shape()
        var index = start
        while index < end, units[index] == Self.space || units[index] == Self.tab || units[index] == Self.greaterThan {
            if units[index] == Self.greaterThan {
                shape.quotes += 1
            }
            index += 1
        }
        shape.isBlank = index == end
        guard !shape.isBlank else { return shape }
        shape.column = column(of: line, afterQuotes: shape.quotes)
        guard !notItems.contains(line) else { return shape }
        // A list marker and the blank space after it: `-`, `+`, `*`, or up to nine digits and `.` or `)`.
        let markerStart = index
        var markerEnd = index
        var number: NSRange?
        if units[index] == Self.dash || units[index] == Self.plus || units[index] == Self.asterisk {
            markerEnd = index + 1
        } else {
            while markerEnd < end, markerEnd - markerStart < 9, Self.isDigit(units[markerEnd]) {
                markerEnd += 1
            }
            guard markerEnd > markerStart, markerEnd < end, units[markerEnd] == Self.period || units[markerEnd] == Self.parenthesis else {
                return shape
            }
            number = NSRange(location: markerStart, length: markerEnd - markerStart)
            markerEnd += 1
        }
        guard markerEnd < end, units[markerEnd] == Self.space || units[markerEnd] == Self.tab else { return shape }
        var spacing = 0
        var textStart = markerEnd
        let markerColumn = shape.column + (markerEnd - markerStart)
        while textStart < end, units[textStart] == Self.space || units[textStart] == Self.tab {
            spacing = units[textStart] == Self.tab ? spacing + 4 - (markerColumn + spacing) % 4 : spacing + 1
            textStart += 1
        }
        shape.number = number
        shape.contentColumn = markerColumn + (textStart < end && (1...4).contains(spacing) ? spacing : 1)
        return shape
    }

    /// The indentation after the first `quotes` quote marks of `line`, each with one space after it, in columns.
    func column(of line: Int, afterQuotes quotes: Int) -> Int {
        indentation(of: line, afterQuotes: quotes).reduce(0) { column, index in
            units[index] == Self.tab ? column + 4 - column % 4 : column + 1
        }
    }

    /// Where the blank space after the first `quotes` quote marks of `line`, each with one space after it, starts and
    /// ends.
    func indentation(of line: Int, afterQuotes quotes: Int) -> Range<Int> {
        let end = contentEnds[line]
        var index = lines[line].location
        for _ in 0..<quotes {
            while index < end, units[index] != Self.greaterThan {
                index += 1
            }
            index = min(index + 1, end)
            if index < end, units[index] == Self.space {
                index += 1
            }
        }
        let start = index
        while index < end, units[index] == Self.space || units[index] == Self.tab {
            index += 1
        }
        return start..<index
    }

    private static func isDigit(_ unit: UInt16) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }

    private static let lineFeed: UInt16 = 0x0A
    private static let carriageReturn: UInt16 = 0x0D
    private static let space: UInt16 = 0x20
    private static let tab: UInt16 = 0x09
    private static let greaterThan: UInt16 = 0x3E
    private static let dash: UInt16 = 0x2D
    private static let plus: UInt16 = 0x2B
    private static let asterisk: UInt16 = 0x2A
    private static let period: UInt16 = 0x2E
    private static let parenthesis: UInt16 = 0x29
    private static let backtick: UInt16 = 0x60
    private static let tilde: UInt16 = 0x7E
}

/// What folds in one version of the note, by line.
private struct FoldLines {
    /// The lines a fold hides: in the editor, as its whole section, and in reading view, for a list item.
    struct Hidden {
        let editor: IndexSet
        let section: IndexSet
        let reading: IndexSet
    }

    let lines: [NSRange]
    let ranges: FoldRanges
    /// Whether `items` was worked out, which only folded list items need.
    let readsItems: Bool
    /// The lines reading view hides under each list item while it's folded, by the line the item starts on.
    let items: [Int: IndexSet]

    init(text: String, blocks: [LivePreview.Block], readsItems: Bool) {
        lines = LineLayout.lines(of: Array(text.utf16)).lines
        ranges = FoldRanges(text as NSString, blocks: blocks)
        self.readsItems = readsItems
        items = readsItems ? Self.itemLines(in: text) : [:]
    }

    func hidden(by fold: FoldRanges.Fold) -> Hidden {
        Hidden(
            editor: lines(of: fold.body),
            section: lines(of: self.fold(like: fold, at: fold.header.location)?.body),
            reading: fold.kind == .listItem ? readingLines(ofItemAt: fold.header.location) : IndexSet()
        )
    }

    /// The fold of the same kind as `fold` whose first line starts at `location`.
    func fold(like fold: FoldRanges.Fold, at location: Int) -> FoldRanges.Fold? {
        ranges.folds.first { $0.header.location == location && $0.kind.isSameKind(as: fold.kind) }
    }

    func readingLines(ofItemAt location: Int) -> IndexSet {
        items[line(at: location)] ?? IndexSet()
    }

    func line(at location: Int) -> Int {
        LineLayout.line(at: location, in: lines)
    }

    /// The lines `range` touches.
    func lines(of range: NSRange?) -> IndexSet {
        guard let range, range.length > 0 else { return IndexSet() }
        return IndexSet(integersIn: line(at: range.location)...line(at: NSMaxRange(range) - 1))
    }

    /// Reading view shows a folded item's first block and hides the rest, a line that continues the paragraph above
    /// it without being indented included, so these come from the parser rather than from indentation. Blank lines
    /// at the end of a block, which the parser can count in, are left out.
    private static func itemLines(in text: String) -> [Int: IndexSet] {
        let nsText = text as NSString
        let lines = LineLayout.lines(of: Array(text.utf16)).lines
        func isBlank(_ line: Int) -> Bool {
            nsText.substring(with: lines[line]).allSatisfy(\.isWhitespace)
        }
        var items: [Int: IndexSet] = [:]
        func visit(_ markup: Markup) {
            if let item = markup as? ListItem, let start = item.range?.lowerBound.line {
                var hidden = IndexSet()
                for child in item.children.dropFirst() {
                    guard let range = child.range else { continue }
                    let first = range.lowerBound.line - 1
                    var last = min(max(range.lowerBound.line, range.upperBound.line) - 1, lines.count - 1)
                    while last > first, isBlank(last) {
                        last -= 1
                    }
                    hidden.insert(integersIn: first...max(first, last))
                }
                items[start - 1] = hidden
            }
            for child in markup.children {
                visit(child)
            }
        }
        visit(ParsedNote(text).document)
        return items
    }
}

/// A folded fold's first line and the lines it hides, which may leave out lines typed under the first one.
private struct FoldSpan {
    let header: Int
    let body: ClosedRange<Int>

    var lines: ClosedRange<Int> { header...body.upperBound }

    func touches(_ range: ClosedRange<Int>) -> Bool {
        range.contains(header) || range.overlaps(body)
    }
}

/// Text past `after` in a moving line grows or shrinks by `by`, as when an item's number changes length.
private struct Shift {
    let after: Int
    let by: Int
}

/// Where moving lines go: from `from` before the move to `to` after it, `length` long, with the text past each number
/// shifted as `shifts` say.
private struct Relocation {
    let from: NSRange
    let to: Int
    let length: Int
    let shifts: [Shift]

    /// Where `location`, inside `from` or at its edges, is afterwards.
    func map(_ location: Int) -> Int {
        let offset = min(max(location - from.location, 0), from.length)
        let shifted = shifts.reduce(offset) { shifted, shift in offset >= shift.after ? shifted + shift.by : shifted }
        return to + min(max(shifted, 0), length)
    }

    func map(_ range: NSRange) -> NSRange {
        let start = map(range.location)
        return NSRange(location: start, length: max(map(NSMaxRange(range)) - start, 0))
    }
}

private extension ClosedRange where Bound == Int {
    func encloses(_ other: ClosedRange<Int>) -> Bool {
        lowerBound <= other.lowerBound && other.upperBound <= upperBound
    }
}
