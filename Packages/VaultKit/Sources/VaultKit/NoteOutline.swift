import Foundation
import Markdown

/// A heading as Obsidian's Outline pane lists it.
public struct OutlineHeading: Equatable, Sendable, Identifiable {
    public let level: Int
    /// As reading view shows it, without its Markdown: `Fase 2` for `## Fase **2**`.
    public let text: String
    /// How far the outline indents it: 0 under no heading, 1 under one, and so on. A heading that skips a level,
    /// like `###` right under `#`, still sits one step in.
    public let depth: Int
    /// The headings it sits under and itself, as the note writes them, outermost first, the way
    /// `[[Note#Plan#Week 1]]` names it.
    public let path: [String]
    /// Zero-based, counting the frontmatter.
    public let line: Int
    /// The heading's lines, both of them for a setext heading, without the last line break, in UTF-16 units.
    public let range: NSRange
    /// The heading with everything under it, up to the next heading at its level or above, in UTF-16 units.
    public let section: NSRange

    public var id: Int { range.location }

    public var subpath: LinkSubpath { .headings(path) }
}

/// A section the outline moves, and where that leaves the note's headings.
public struct SectionMove: Equatable, Sendable {
    /// In order and not overlapping, so an editor makes them as one undo step.
    public let edits: [TextEdit]
    /// Before the move, in UTF-16 units.
    let section: NSRange
    /// Where the section starts once the edits are made, in UTF-16 units.
    let newLocation: Int

    /// Where the heading that started at `location` before the move starts after it, which is its id in the
    /// outline of the new text. The moved section's headings go with it, and the others shift by the text taken
    /// out or put in before them.
    public func location(after location: Int) -> Int {
        if NSLocationInRange(location, section) {
            return newLocation + location - section.location
        }
        let shift = edits
            .filter { NSMaxRange($0.range) <= location }
            .reduce(0) { $0 + ($1.replacement as NSString).length - $1.range.length }
        return location + shift
    }

    /// Which of `headings`, by location before the move, are missing from `moved` where the move put them, because
    /// the text above swallowed them.
    func lostHeadings(_ headings: [OutlineHeading], in moved: String) -> Set<Int> {
        let after = Dictionary(
            NoteOutline.headings(in: moved).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let lost = headings.filter { heading in
            guard let found = after[location(after: heading.id)] else { return true }
            return found.level != heading.level || found.text != heading.text
        }
        return Set(lost.map(\.id))
    }
}

/// A note's headings, for the Outline pane: what it lists, which one the caret is under, and how dragging one
/// moves its section.
public enum NoteOutline {
    /// The headings at the top level of the note. Like Obsidian's Outline, it leaves out the ones inside quotes,
    /// callouts and lists, which belong to the section they sit in, and the ones in comments.
    public static func headings(in text: String) -> [OutlineHeading] {
        let note = ParsedNote(text)
        let found = parsedHeadings(in: note)

        var outline: [OutlineHeading] = []
        var enclosing: [(level: Int, written: String)] = []
        for (index, heading) in found.enumerated() {
            while let last = enclosing.last, last.level >= heading.level {
                enclosing.removeLast()
            }
            let depth = enclosing.count
            enclosing.append((heading.level, heading.written))

            let next = found[(index + 1)...].first { $0.level <= heading.level }
            outline.append(OutlineHeading(
                level: heading.level,
                text: heading.text,
                depth: depth,
                path: enclosing.map(\.written),
                line: note.map.line(of: heading.lineStart),
                range: NSRange(heading.lines, in: text),
                section: NSRange(heading.lineStart..<(next?.lineStart ?? text.endIndex), in: text)
            ))
        }
        return outline
    }

    /// The heading whose section holds `location`, in UTF-16 units: the last one that starts at or before it.
    public static func headingIndex(at location: Int, in headings: [OutlineHeading]) -> Int? {
        headings.lastIndex { $0.range.location <= location }
    }

    /// Moves the section of `headings[index]` to just before `headings[destination]`, or to the end of the note
    /// when `destination` is `headings.count`, as dragging a heading in the outline does.
    ///
    /// Only the sections' text moves. The line breaks and blank lines between sections stay put, so sections stay
    /// apart and the note keeps its ending. If that leaves a heading under a paragraph that would swallow it, as a
    /// paragraph swallows the first line of a setext heading, that heading gets a blank line above it.
    ///
    /// Nil when nothing would move: the destination is inside the section or right at either end of it.
    public static func moveSection(_ index: Int, before destination: Int, in headings: [OutlineHeading], text: String) -> SectionMove? {
        guard headings.indices.contains(index), (0...headings.count).contains(destination) else { return nil }
        let section = headings[index].section
        let nsText = text as NSString
        let target = destination < headings.count ? headings[destination].section.location : nsText.length
        guard target < section.location || target > NSMaxRange(section) else { return nil }

        let move = sectionMove(section, to: target, in: nsText, blankLineAbove: [])
        let lost = move.lostHeadings(headings, in: TextEdit.applying(move.edits, to: text))
        guard !lost.isEmpty else { return move }
        return sectionMove(section, to: target, in: nsText, blankLineAbove: lost)
    }

    /// Moves `section` to `target` and leaves the separators between sections where they are. Each heading in
    /// `blankLineAbove`, by its location before the move, also gets a line break above it when it has no blank
    /// line there.
    private static func sectionMove(_ section: NSRange, to target: Int, in text: NSString, blankLineAbove: Set<Int>) -> SectionMove {
        let lineBreak = text.range(of: "\r\n").location != NSNotFound ? "\r\n" : "\n"
        // A line break when the heading at `heading` lands under `gap` without a blank line and needs one.
        func padding(_ gap: NSRange, above heading: Int) -> String {
            let lineBreaks = text.substring(with: gap).count { $0 == "\n" || $0 == "\r\n" }
            return blankLineAbove.contains(heading) && lineBreaks < 2 ? lineBreak : ""
        }
        let content = withoutTrailingBlankLines(section, in: text)
        let moved = text.substring(with: content)
        let movedGap = NSRange(NSMaxRange(content)..<NSMaxRange(section))

        if target < section.location {
            // The section takes the separator that was before it and leaves its own behind, after the text it passes.
            let before = withoutTrailingBlankLines(NSRange(0..<target), in: text)
            let passed = withoutTrailingBlankLines(NSRange(target..<section.location), in: text)
            let passedGap = NSRange(NSMaxRange(passed)..<section.location)
            let aboveSection = padding(NSRange(NSMaxRange(before)..<target), above: section.location)
            let abovePassed = padding(passedGap, above: target)
            let aboveNext = padding(movedGap, above: NSMaxRange(section))
            return SectionMove(
                edits: [
                    TextEdit(
                        range: NSRange(location: target, length: 0),
                        replacement: aboveSection + moved + text.substring(with: passedGap) + abovePassed
                    ),
                    TextEdit(range: NSRange(passedGap.location..<NSMaxRange(content)), replacement: aboveNext),
                ],
                section: section,
                newLocation: target + (aboveSection as NSString).length
            )
        }

        // The section goes in just before the separator that ends the text it passes, with its own separator in front.
        let before = withoutTrailingBlankLines(NSRange(0..<section.location), in: text)
        let passed = withoutTrailingBlankLines(NSRange(NSMaxRange(section)..<target), in: text)
        let abovePassed = padding(NSRange(NSMaxRange(before)..<section.location), above: NSMaxRange(section))
        let aboveSection = padding(movedGap, above: section.location)
        let aboveNext = padding(NSRange(NSMaxRange(passed)..<target), above: target)
        let inFront = text.substring(with: movedGap) + aboveSection
        return SectionMove(
            edits: [
                TextEdit(range: section, replacement: abovePassed),
                TextEdit(range: NSRange(location: NSMaxRange(passed), length: 0), replacement: inFront + moved + aboveNext),
            ],
            section: section,
            newLocation: NSMaxRange(passed) - section.length + (abovePassed as NSString).length + (inFront as NSString).length
        )
    }

    /// Where Move Section Up or Down sends the section of `headings[index]`, as a destination for `moveSection`:
    /// before the section of the heading above it at its level, or after the one below it. Nil when no heading at
    /// its level sits there inside the same parent.
    public static func destination(movingSectionOf index: Int, up: Bool, in headings: [OutlineHeading]) -> Int? {
        guard headings.indices.contains(index) else { return nil }
        let level = headings[index].level
        // The headings at this level or above. A higher one is the parent's end or start.
        let bounds = headings.indices.filter { headings[$0].level <= level }
        if up {
            guard let previous = bounds.last(where: { $0 < index }), headings[previous].level == level else { return nil }
            return previous
        }
        guard let next = bounds.first(where: { $0 > index }), headings[next].level == level else { return nil }
        return bounds.first { $0 > next } ?? headings.count
    }

    /// `range` up to the end of its last line that isn't blank, without that line's break.
    private static func withoutTrailingBlankLines(_ range: NSRange, in text: NSString) -> NSRange {
        let spaces: Set<unichar> = [0x20, 0x09, 0x0A, 0x0D]
        var end = NSMaxRange(range)
        while end > range.location, spaces.contains(text.character(at: end - 1)) {
            end -= 1
        }
        // Trailing spaces on that line, like a hard line break, stay with it.
        while end < NSMaxRange(range), ![0x0A, 0x0D].contains(text.character(at: end)) {
            end += 1
        }
        return NSRange(location: range.location, length: end - range.location)
    }

    private struct ParsedHeading {
        let level: Int
        let text: String
        let written: String
        let lineStart: String.Index
        let lines: Range<String.Index>
    }

    private static func parsedHeadings(in note: ParsedNote) -> [ParsedHeading] {
        // A `%%` inside a formula is text, and only a parse that reads formulas knows where they are. That parse
        // masks them, though, so the headings come from the plain one.
        let readsFormulas = note.text.contains("%%") && note.text.contains("$")
        let comments = CommentRanges(ranges: (readsFormulas ? ParsedNote(note.text, readsMath: true) : note).comments())
        return note.document.children.compactMap { child -> ParsedHeading? in
            guard let heading = child as? Markdown.Heading,
                  let range = heading.range.flatMap(note.map.range(of:)),
                  !comments.holds(range.lowerBound) else { return nil }
            let first = note.map.line(of: range.lowerBound)
            let last = AnchorLocator.lastLine(ofHeadingOn: first, in: note.map)
            let lineStart = note.map.contentRange(ofLine: first).lowerBound
            return ParsedHeading(
                level: heading.level,
                text: heading.plainText.trimmingCharacters(in: .whitespaces),
                written: AnchorLocator.writtenText(of: note.text[range]).trimmingCharacters(in: .whitespaces),
                lineStart: lineStart,
                lines: lineStart..<note.map.contentRange(ofLine: last).upperBound
            )
        }
    }
}
