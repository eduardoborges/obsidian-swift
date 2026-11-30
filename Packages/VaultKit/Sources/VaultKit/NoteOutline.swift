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
    /// The heading with everything under it, up to the next heading at its level or above, in UTF-16 units. Nil for
    /// a heading inside a quote, callout or list, whose section can't move on its own.
    public let section: NSRange?

    public var id: Int { range.location }

    public var subpath: LinkSubpath { .headings(path) }
}

/// A note's headings, for the Outline pane: what it lists, which one the caret is under, and how dragging one
/// moves its section.
public enum NoteOutline {
    public static func headings(in text: String) -> [OutlineHeading] {
        let note = ParsedNote(text)
        let found = parsedHeadings(in: note)
        // Only headings at the top of the note start and end sections. One in a callout belongs to the callout.
        let sectionStarts = found.filter(\.isTopLevel)

        var outline: [OutlineHeading] = []
        var enclosing: [(level: Int, written: String)] = []
        for heading in found {
            while let last = enclosing.last, last.level >= heading.level {
                enclosing.removeLast()
            }
            let depth = enclosing.count
            enclosing.append((heading.level, heading.written))

            var section: NSRange?
            if heading.isTopLevel {
                let next = sectionStarts.first { $0.lineStart > heading.lineStart && $0.level <= heading.level }
                section = NSRange(heading.lineStart..<(next?.lineStart ?? text.endIndex), in: text)
            }
            outline.append(OutlineHeading(
                level: heading.level,
                text: heading.text,
                depth: depth,
                path: enclosing.map(\.written),
                line: note.map.line(of: heading.lineStart),
                range: NSRange(heading.lines, in: text),
                section: section
            ))
        }
        return outline
    }

    /// The heading whose section holds `location`, in UTF-16 units: the last one that starts at or before it.
    public static func headingIndex(at location: Int, in headings: [OutlineHeading]) -> Int? {
        headings.lastIndex { $0.range.location <= location }
    }

    /// The edits that move the section of `headings[index]` to just before `headings[destination]`, or to the end
    /// of the note when `destination` is `headings.count`, as dragging a heading in the outline does. The edits are
    /// in order and don't overlap, so an editor makes them as one undo step.
    ///
    /// Nil when nothing would move: the destination is inside the section or right at either end of it, or one of
    /// the two headings sits in a quote, callout or list.
    public static func moveSection(_ index: Int, before destination: Int, in headings: [OutlineHeading], text: String) -> [TextEdit]? {
        guard headings.indices.contains(index), (0...headings.count).contains(destination),
              let section = headings[index].section else { return nil }
        let nsText = text as NSString
        let target: Int
        if destination < headings.count {
            guard let other = headings[destination].section else { return nil }
            target = other.location
        } else {
            target = nsText.length
        }
        guard target < section.location || target > NSMaxRange(section) else { return nil }

        let lineBreak = text.contains("\r\n") ? "\r\n" : "\n"
        var moved = nsText.substring(with: section)
        var removed = section
        if !endsWithLineBreak(nsText, before: NSMaxRange(section)) {
            // The note's last section, with no line break after it. It takes the one that ended the line before it,
            // so the note still ends without one.
            moved += lineBreak
            let before = lineBreakLength(nsText, endingAt: section.location)
            removed = NSRange(location: section.location - before, length: section.length + before)
        } else if target == nsText.length, !endsWithLineBreak(nsText, before: nsText.length) {
            // The section becomes the last one, so its line break goes in front of it instead.
            moved = lineBreak + moved.dropLast(moved.hasSuffix("\r\n") || moved.hasSuffix("\n") ? 1 : 0)
        }

        let insertion = TextEdit(range: NSRange(location: target, length: 0), replacement: moved)
        let deletion = TextEdit(range: removed, replacement: "")
        return target < removed.location ? [insertion, deletion] : [deletion, insertion]
    }

    /// Where Move Section Up or Down sends the section of `headings[index]`, as a destination for `moveSection`:
    /// before the section of the heading above it at its level, or after the one below it. Nil when no heading at
    /// its level sits there inside the same parent, or when its section can't move.
    public static func destination(movingSectionOf index: Int, up: Bool, in headings: [OutlineHeading]) -> Int? {
        guard headings.indices.contains(index), headings[index].section != nil else { return nil }
        let level = headings[index].level
        // The headings that start a section at this level or above. A higher one is the parent's end or start.
        let bounds = headings.indices.filter { headings[$0].section != nil && headings[$0].level <= level }
        if up {
            guard let previous = bounds.last(where: { $0 < index }), headings[previous].level == level else { return nil }
            return previous
        }
        guard let next = bounds.first(where: { $0 > index }), headings[next].level == level else { return nil }
        return bounds.first { $0 > next } ?? headings.count
    }

    private static func endsWithLineBreak(_ text: NSString, before end: Int) -> Bool {
        end > 0 && [0x0A, 0x0D].contains(text.character(at: end - 1))
    }

    /// 2 for `\r\n`, 1 for `\n`, 0 when `location` doesn't follow a line break.
    private static func lineBreakLength(_ text: NSString, endingAt location: Int) -> Int {
        guard location > 0, text.character(at: location - 1) == 0x0A else { return 0 }
        return location > 1 && text.character(at: location - 2) == 0x0D ? 2 : 1
    }

    private struct ParsedHeading {
        let level: Int
        let text: String
        let written: String
        let lineStart: String.Index
        let lines: Range<String.Index>
        let isTopLevel: Bool
    }

    private static func parsedHeadings(in note: ParsedNote) -> [ParsedHeading] {
        var headings: [ParsedHeading] = []
        func visit(_ markup: Markup, isTopLevel: Bool) {
            if let heading = markup as? Markdown.Heading {
                guard let range = heading.range.flatMap(note.map.range(of:)) else { return }
                let first = note.map.line(of: range.lowerBound)
                let last = AnchorLocator.lastLine(ofHeadingOn: first, in: note.map)
                let lineStart = note.map.contentRange(ofLine: first).lowerBound
                headings.append(ParsedHeading(
                    level: heading.level,
                    text: heading.plainText.trimmingCharacters(in: .whitespaces),
                    written: AnchorLocator.writtenText(of: note.text[range]).trimmingCharacters(in: .whitespaces),
                    lineStart: lineStart,
                    lines: lineStart..<note.map.contentRange(ofLine: last).upperBound,
                    isTopLevel: isTopLevel
                ))
                return
            }
            for child in markup.children where child is BlockMarkup {
                visit(child, isTopLevel: false)
            }
        }
        for child in note.document.children {
            visit(child, isTopLevel: true)
        }
        return headings
    }
}
