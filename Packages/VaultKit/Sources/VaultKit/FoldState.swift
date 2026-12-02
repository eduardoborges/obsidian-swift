import Foundation

/// What a note has folded in the editor. Each fold keeps the lines it hid and moves with the edits around it, as
/// CodeMirror keeps folds in Obsidian, so a line typed under a folded section doesn't fold away with it. An edit that
/// reaches into a fold unfolds it, since what it changed would be out of sight.
public struct FoldState: Equatable, Sendable {
    public typealias Fold = FoldRanges.Fold

    /// In the order of their headers. A fold can sit inside another one.
    public private(set) var folds: [Fold]

    public init(_ folds: [Fold] = []) {
        self.folds = folds.sorted { $0.header.location < $1.header.location }
    }

    public var isEmpty: Bool { folds.isEmpty }

    public func fold(withHeaderAt location: Int) -> Fold? {
        folds.first { $0.header.location == location }
    }

    /// Adds `fold`, in place of any fold with the same header.
    public mutating func insert(_ fold: Fold) {
        folds.removeAll { $0.header.location == fold.header.location }
        let index = folds.firstIndex { $0.header.location > fold.header.location } ?? folds.endIndex
        folds.insert(fold, at: index)
    }

    @discardableResult
    public mutating func remove(headerAt location: Int) -> Fold? {
        guard let index = folds.firstIndex(where: { $0.header.location == location }) else { return nil }
        return folds.remove(at: index)
    }

    /// Unfolds the folds `shouldUnfold` picks and returns them.
    @discardableResult
    public mutating func removeAll(where shouldUnfold: (Fold) -> Bool) -> [Fold] {
        let removed = folds.filter(shouldUnfold)
        folds.removeAll(where: shouldUnfold)
        return removed
    }

    // MARK: The caret

    /// The outermost fold that hides `location` from the caret: from the start of its first hidden line to the
    /// end of its last one. A fold that runs to the end of a note with no final line break hides the very end too.
    public func fold(hiding location: Int, in text: NSString) -> Fold? {
        folds.first { Self.fold($0, hides: location, in: text) }
    }

    /// Where a caret at `location` goes so it isn't inside a fold: going forward, to the line after the fold, and
    /// going back, or when no line follows it, to the end of the fold's first line.
    public func snappedCaret(_ location: Int, movingBackward: Bool, in text: NSString) -> Int {
        var caret = location
        // A fold can end right where another starts, so keep snapping until the caret settles.
        for _ in 0..<8 {
            guard let fold = fold(hiding: caret, in: text) else { break }
            let after = NSMaxRange(fold.body)
            caret = movingBackward || Self.fold(fold, hides: after, in: text) ? FoldRanges.lineContentEnd(fold.header, in: text) : after
        }
        return caret
    }

    // MARK: Edits

    /// Moves the folds along with `edit`, which made `text` out of the text they were folded in, and unfolds the
    /// ones it reached into: anything in a fold's hidden lines, or the line break that ends its first line.
    /// Typing at the end of the first line leaves the fold as it is. Returns the folds it unfolded, where they were.
    @discardableResult
    public mutating func apply(_ edit: LivePreviewTracker.Edit, in text: NSString) -> [Fold] {
        let replaced = NSRange(location: edit.range.location, length: NSMaxRange(edit.range) - edit.changeInLength - edit.range.location)
        var kept: [Fold] = []
        var unfolded: [Fold] = []
        for fold in folds {
            let guarded = NSRange(location: fold.body.location - 1, length: fold.body.length + 1)
            let reaches = replaced.length > 0
                ? NSIntersectionRange(replaced, guarded).length > 0
                : NSLocationInRange(replaced.location, fold.body)
            let body = edit.map(fold.body)
            if reaches || NSMaxRange(body) > text.length {
                unfolded.append(fold)
                continue
            }
            // The first line again, which an edit at its start or end could have left the mapped range short of.
            let start = min(edit.map(NSRange(location: fold.header.location, length: 0)).location, text.length)
            kept.append(Fold(kind: fold.kind, header: text.lineRange(for: NSRange(location: start, length: 0)), body: body))
        }
        folds = kept
        return unfolded
    }

    /// The folds among `folds`, kept from an earlier version of the note, to fold again now that Undo or Redo brought
    /// that version back: the ones not folded just as they were, whose first line still starts a fold of their kind
    /// in `ranges`, and whose lines are inside `text`. A fold on the same line can hide other lines, as when an edit
    /// that Undo took back left out its last line break.
    public func refoldable(_ folds: [Fold], of ranges: FoldRanges, in text: NSString) -> [Fold] {
        folds.filter { candidate in
            fold(withHeaderAt: candidate.header.location) != candidate && NSMaxRange(candidate.body) <= text.length
                && ranges.folds.contains { $0.header == candidate.header && $0.kind.isSameKind(as: candidate.kind) }
        }
    }

    /// Unfolds the folds whose first line no longer starts a fold of the same kind in `ranges`, as after its `#`
    /// or list marker was deleted, and returns them.
    @discardableResult
    public mutating func keepOnly(foldsIn ranges: FoldRanges) -> [Fold] {
        removeAll { fold in
            !ranges.folds.contains { $0.header.location == fold.header.location && $0.kind.isSameKind(as: fold.kind) }
        }
    }

    // MARK: Lines

    /// The zero-based lines the folds start on, in the order of `folds`, which is how they're stored between launches
    /// and how reading view knows them.
    public func headerLines(in text: NSString) -> [Int] {
        NoteLines.lines(at: folds.map(\.header.location), in: text)
    }

    /// The folds of `ranges` that start on `lines`. Lines where nothing folds are left out.
    public init(lines: some Sequence<Int>, of ranges: FoldRanges, in text: NSString) {
        let starts = Set(lines.compactMap { NoteLines.location(ofLine: $0, in: text) })
        self.init(ranges.folds.filter { starts.contains($0.header.location) })
    }

    private static func fold(_ fold: Fold, hides location: Int, in text: NSString) -> Bool {
        let end = NSMaxRange(fold.body)
        if location >= fold.body.location && location < end { return true }
        // The end of a last hidden line with no line break after it.
        return location == end && end == text.length && fold.body.length > 0 && FoldRanges.lineContentEnd(fold.body, in: text) == end
    }
}

extension FoldRanges.Fold.Kind {
    /// The same kind of fold, whatever a heading's level.
    func isSameKind(as other: Self) -> Bool {
        switch (self, other) {
        case (.heading, .heading), (.listItem, .listItem), (.callout, .callout): true
        default: false
        }
    }
}

/// Zero-based line numbers as cmark counts them for reading view: lines break at LF, CR and CRLF only.
public enum NoteLines {
    /// How many lines `text` has. An empty text, or a last line break, still makes a line.
    public static func count(in text: NSString) -> Int {
        lines(at: [text.length], in: text)[0] + 1
    }

    /// Where a zero-based line starts, or nil past the last line.
    public static func location(ofLine line: Int, in text: NSString) -> Int? {
        EditingRules.location(ofLine: line, in: text)
    }

    /// The lines that `locations`, in ascending order, are on, read in one pass over the text.
    public static func lines(at locations: [Int], in text: NSString) -> [Int] {
        var lines: [Int] = []
        lines.reserveCapacity(locations.count)
        var line = 0
        var index = 0
        for location in locations {
            let target = min(location, text.length)
            while index < target {
                let character = text.character(at: index)
                if character == 0x0A || (character == 0x0D && (index + 1 >= text.length || text.character(at: index + 1) != 0x0A)) {
                    line += 1
                }
                index += 1
            }
            lines.append(line)
        }
        return lines
    }
}
