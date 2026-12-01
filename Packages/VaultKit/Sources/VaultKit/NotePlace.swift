import Foundation

/// Where a note's view was when the window left it: the scroll and the caret, which Obsidian keeps in each history
/// entry for Back and Forward.
public struct NotePlace: Hashable, Sendable {
    /// A spot in the note: a zero-based line, counted with the frontmatter, and a column in UTF-16 units.
    public struct Position: Hashable, Sendable {
        public var line: Int
        public var column: Int

        public init(line: Int, column: Int) {
            self.line = line
            self.column = column
        }

        public init(location: Int, in text: NSString) {
            let location = min(max(location, 0), text.length)
            line = NoteLines.lines(at: [location], in: text)[0]
            column = location - (NoteLines.location(ofLine: line, in: text) ?? 0)
        }

        /// The UTF-16 location in `text`, which can have changed since. A column past the end of its line stays on
        /// the line, and a line past the end of the text goes to the end.
        public func location(in text: NSString) -> Int {
            guard let start = NoteLines.location(ofLine: line, in: text) else { return text.length }
            var end = start
            while end < text.length, text.character(at: end) != 0x0A, text.character(at: end) != 0x0D {
                end += 1
            }
            return start + min(max(column, 0), end - start)
        }
    }

    /// The editor's selection, by its start and end, which are the same for a caret.
    public struct Selection: Hashable, Sendable {
        public var from: Position
        public var to: Position

        public init(from: Position, to: Position) {
            self.from = from
            self.to = to
        }

        public init(_ range: NSRange, in text: NSString) {
            from = Position(location: range.location, in: text)
            to = Position(location: NSMaxRange(range), in: text)
        }

        public func range(in text: NSString) -> NSRange {
            let start = from.location(in: text)
            return NSRange(location: start, length: max(to.location(in: text) - start, 0))
        }
    }

    /// The line at the top of the view, plus the fraction of that line scrolled past. 0 is the top of the note, above
    /// its first line, where the properties are. A line means the same in either editor and in reading view, at any
    /// width.
    public var topLine: Double
    /// Nil in reading view, which has no caret.
    public var selection: Selection?

    public init(topLine: Double, selection: Selection? = nil) {
        self.topLine = topLine
        self.selection = selection
    }
}

/// A view that shows a note and can tell its place in it.
@MainActor
public protocol NotePlaceSource: AnyObject {
    /// Nil when the view can't tell, as before it's on screen.
    var place: NotePlace? { get }
}

/// Maps a scroll offset to a `NotePlace.topLine` and back, from the line and the y where each of a view's blocks
/// starts. A block's lines share its height evenly, as in Obsidian's reading view.
public struct LinePositions: Sendable {
    public struct Start: Hashable, Sendable {
        public let line: Int
        public let y: Double

        public init(line: Int, y: Double) {
            self.line = line
            self.y = y
        }
    }

    private let starts: [Start]
    private let end: Start

    /// `starts` in the order the view shows its blocks. A block that starts on the same line as the one before it
    /// adds nothing. `end` is the line count and the bottom of the content.
    public init(starts: [Start], end: Start) {
        var kept: [Start] = []
        for start in starts where start.line > kept.last?.line ?? -1 {
            kept.append(start)
        }
        self.starts = kept
        self.end = end
    }

    /// The line at `y`, plus the fraction of that line above `y`. Above the first block, where the properties show,
    /// it's 0.
    public func line(at y: Double) -> Double {
        guard let index = starts.lastIndex(where: { $0.y <= y }), y > starts[0].y else { return 0 }
        let start = starts[index]
        let next = index + 1 < starts.count ? starts[index + 1] : end
        guard next.y > start.y, next.line > start.line else { return Double(start.line) }
        return Double(start.line) + Double(next.line - start.line) * min((y - start.y) / (next.y - start.y), 1)
    }

    /// The y of `line`, the reverse of `line(at:)`. The lines above the first block are at 0, the top.
    public func y(at line: Double) -> Double {
        guard line > 0, let index = starts.lastIndex(where: { Double($0.line) <= line }) else { return 0 }
        let start = starts[index]
        let next = index + 1 < starts.count ? starts[index + 1] : end
        guard next.line > start.line else { return start.y }
        return start.y + (next.y - start.y) * min((line - Double(start.line)) / Double(next.line - start.line), 1)
    }
}
