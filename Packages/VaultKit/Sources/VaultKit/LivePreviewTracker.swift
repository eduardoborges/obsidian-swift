import Foundation
import Markdown

/// The live preview of a note while it's being edited. An edit re-analyzes only the blocks around it and
/// moves the rest along, so a keystroke in a long note costs about what it costs in a short one.
///
/// The note is split into regions: one per top-level block, and one per item of a top-level list. Markdown
/// parses a region the same on its own as inside the note, so a region's results hold as long as its text
/// stays the same and the block before it still ends where it did. An edit re-analyzes the regions it
/// touches plus one on each side. When the region after them no longer starts a block (the edit opened a
/// code fence, say), the analysis grows until one does.
///
/// Link reference definitions (`[label]: url`) reach further: a link anywhere in the note can use one. An edit
/// that re-analyzes a region that may hold one, or a link that may use one from elsewhere, analyzes the whole
/// note again. So does an edit that defines a footnote label the note didn't define before, or removes the last
/// definition of one: a reference links to its footnote only while something defines it.
public final class LivePreviewTracker {
    /// Characters that changed between two versions of a text.
    public struct Edit: Equatable, Sendable {
        /// Where the changed characters are in the newer text, in UTF-16 units.
        public var range: NSRange
        /// How much longer the edit made the text.
        public var changeInLength: Int

        public init(range: NSRange, changeInLength: Int) {
            self.range = range
            self.changeInLength = changeInLength
        }

        /// This edit and then `next`, as a single edit.
        public func followed(by next: Edit) -> Edit {
            let earlier = next.map(range)
            return Edit(range: NSUnionRange(earlier, next.range), changeInLength: changeInLength + next.changeInLength)
        }

        /// Where `range`, in the text before this edit, is in the text after it. An end inside the replaced
        /// characters moves to the edge of the new ones.
        public func map(_ range: NSRange) -> NSRange {
            let replacedEnd = NSMaxRange(self.range) - changeInLength
            func map(_ location: Int, isEnd: Bool) -> Int {
                if location < self.range.location || (isEnd && location == self.range.location) { return location }
                if location >= replacedEnd { return location + changeInLength }
                return isEnd ? NSMaxRange(self.range) : self.range.location
            }
            let start = map(range.location, isEnd: false)
            return NSRange(location: start, length: max(map(NSMaxRange(range), isEnd: true) - start, 0))
        }
    }

    /// UTF-16 length of the text last analyzed.
    public private(set) var length = 0
    private var regions: [Region] = []
    /// How many times each label may be defined, by `labelKey`.
    private var definedLabels: [String: Int] = [:]
    /// How many times each footnote label is defined, by `Footnotes.key(of:)`.
    private var definedFootnotes: [String: Int] = [:]
    /// False when the last analysis of the whole note found formulas that may hang on text far from them (see
    /// `MathScanner.spans`), so its regions don't stand alone and the next edit analyzes the whole note again.
    private var mathSettled = true

    public init(_ text: NSString) {
        reset(text)
    }

    /// Analyzes all of `text`.
    public func reset(_ text: NSString) {
        let window = Self.analyze(text, in: NSRange(location: 0, length: text.length), footnotes: nil)
        regions = window.regions
        mathSettled = window.mathSettled
        definedLabels = [:]
        for label in regions.flatMap(\.definitions) {
            definedLabels[label, default: 0] += 1
        }
        definedFootnotes = Self.recount([:], removing: [], adding: regions.flatMap(\.footnotes))
        length = text.length
    }

    /// Catches up with `edit`, which turned the text last analyzed into `text`. Returns the range whose
    /// analysis was redone, which is the only part that needs restyling. Edits that don't fit the text
    /// last analyzed start over from scratch.
    @discardableResult
    public func update(_ text: NSString, after edit: Edit) -> NSRange {
        let replacedEnd = NSMaxRange(edit.range) - edit.changeInLength
        guard mathSettled, text.length == length + edit.changeInLength, edit.range.location >= 0,
              NSMaxRange(edit.range) <= text.length, replacedEnd >= edit.range.location, replacedEnd <= length else {
            reset(text)
            return NSRange(location: 0, length: text.length)
        }

        // The regions the edit touches, including one that only ends or starts where it does.
        let touchedLast = firstRegion { $0.start > replacedEnd } - 1
        // Plus the one before, whose first line the edit can't have changed, so it still starts a block,
        // and the one after, which has to keep starting a block for the rest of the note to stay as it is.
        var first = max(firstRegion { $0.end >= edit.range.location } - 1, 0)
        var last = min(touchedLast + 1, regions.count - 1)
        if mayCloseFrontmatter(text, edit) {
            first = 0
        } else if let stretched = stretchCodeBlock(text, after: edit) {
            return stretched
        }

        while true {
            let start = regions[first].start
            let end = regions[last].end + edit.changeInLength
            let reachesEnd = last == regions.count - 1
            let isWholeNote = first == 0 && reachesEnd
            let footnotes = isWholeNote ? nil : Set(definedFootnotes.keys)
            let window = Self.analyze(text, in: NSRange(location: start, length: end - start), footnotes: footnotes)

            if !reachesEnd {
                if window.frontmatterRunsPast, let fence = Self.frontmatterFence(in: text, from: end) {
                    // The frontmatter now closes at that fence, so the window takes it in and the region after it.
                    last = min(firstRegion { $0.end > fence - edit.changeInLength } + 1, regions.count - 1)
                    continue
                }
                let nextStart = regions[last].start + edit.changeInLength - start
                if !window.blockStarts.contains(nextStart) {
                    // Doubling keeps a fence opened at the top of a long note to a few parses. Once the window
                    // would hold most of what's left, a single parse to the end costs less.
                    last = min(last + (last - first + 1), regions.count - 1)
                    if 2 * (regions[last].end - start) > length - start {
                        last = regions.count - 1
                    }
                    continue
                }
            }
            // A wikilink can run across a CR or CRLF line break, past either end of the window.
            if first > 0, Self.wikiLinkMayCross(text, at: start) {
                first -= 1
                continue
            }
            if !reachesEnd, Self.wikiLinkMayCross(text, at: end) {
                last += 1
                continue
            }
            if !isWholeNote, !window.mathSettled || !standsAlone(window, at: start, replacing: first...last, in: text)
                || redefinesFootnotes(window, replacing: first...last) {
                first = 0
                last = regions.count - 1
                continue
            }

            for label in regions[first...last].flatMap(\.definitions) {
                definedLabels[label, default: 0] -= 1
                if definedLabels[label] == 0 { definedLabels[label] = nil }
            }
            for label in window.regions.flatMap(\.definitions) {
                definedLabels[label, default: 0] += 1
            }
            definedFootnotes = Self.recount(definedFootnotes, removing: regions[first...last].flatMap(\.footnotes), adding: window.regions.flatMap(\.footnotes))
            mathSettled = window.mathSettled
            regions.replaceSubrange(first...last, with: window.regions.map { region in
                var region = region
                region.start += start
                return region
            })
            for index in (first + window.regions.count)..<regions.count {
                regions[index].start += edit.changeInLength
            }
            length = text.length
            return NSRange(location: start, length: end - start)
        }
    }

    /// An edit between the fences of a top-level code block that makes no line look like a fence only stretches
    /// the block: its results and everything after it just move. So typing in a long code block, or under a fence
    /// that nothing closes yet, parses nothing. Returns the block's range, or nil when the edit doesn't fit.
    private func stretchCodeBlock(_ text: NSString, after edit: Edit) -> NSRange? {
        guard let index = region(containing: edit.range.location) else { return nil }
        let region = regions[index]
        guard region.blocks.count == 1, case .codeBlock = region.blocks[0].kind, region.links.isEmpty,
              region.inlineHidden.isEmpty, region.inlineLinks.isEmpty, region.embeds.isEmpty, region.inlineEmbeds.isEmpty,
              region.math.isEmpty,
              let opening = region.hidden.first, opening.foldsLines, region.hidden.count <= 2 else { return nil }

        // In the region's own coordinates, before the edit.
        let from = edit.range.location - region.start
        let to = NSMaxRange(edit.range) - edit.changeInLength - region.start
        let contentEnd = region.hidden.count == 2 ? region.hidden[1].range.location : region.length
        guard from > NSMaxRange(opening.range), to < contentEnd else { return nil }
        // Every range has to hold the edit whole or miss it, with no end at its edges.
        var straddles = false
        _ = region.mapRanges { range in
            if (from...to).contains(range.location) || (from...to).contains(NSMaxRange(range)) { straddles = true }
            return range
        }
        guard !straddles else { return nil }

        // A line that could close the fence ends the block, including the one after a line break the edit typed.
        let edited = text.lineRange(for: NSRange(location: edit.range.location, length: min(edit.range.length + 1, text.length - edit.range.location)))
        var makesFence = false
        text.enumerateSubstrings(in: edited, options: .byLines) { line, _, _, stop in
            let content = line?.drop { $0 == " " || $0 == "\t" } ?? ""
            if content.hasPrefix("```") || content.hasPrefix("~~~") {
                makesFence = true
                stop.pointee = true
            }
        }
        // A wikilink across either edge would join the block to the region next to it. And the last line has to
        // stay as it is, since a definition there counts (see `definitionLabels`).
        let end = region.end + edit.changeInLength
        guard !makesFence, !Self.wikiLinkMayCross(text, at: region.start), !Self.wikiLinkMayCross(text, at: end),
              NSMaxRange(edited) < end else { return nil }

        let delta = edit.changeInLength
        regions[index] = region.mapRanges { range in
            if range.location > to { return NSRange(location: range.location + delta, length: range.length) }
            if NSMaxRange(range) > to { return NSRange(location: range.location, length: range.length + delta) }
            return range
        }
        regions[index].length += delta
        for later in (index + 1)..<regions.count {
            regions[later].start += delta
        }
        length = text.length
        return NSRange(location: region.start, length: region.length + delta)
    }

    /// Whether the window's analysis holds without the rest of the note as far as link reference definitions go:
    /// the window held none before the edit and holds none after it, and no link in it may use one from outside.
    /// Whether a line defines a link depends on the blocks around it, which the edit may have changed anywhere
    /// in the window, so a definition there sends the edit to the whole note.
    private func standsAlone(_ window: Window, at start: Int, replacing old: ClosedRange<Int>, in text: NSString) -> Bool {
        guard regions[old].allSatisfy({ $0.definitions.isEmpty }), window.regions.allSatisfy({ $0.definitions.isEmpty }) else {
            return false
        }
        guard !definedLabels.isEmpty else { return true }
        let end = start + (window.regions.last?.end ?? 0)
        return Self.referenceLabels(in: text, range: NSRange(location: start, length: end - start)).isDisjoint(with: definedLabels.keys)
    }

    /// Whether the window defines a footnote label that the rest of the note doesn't, or drops the last definition of
    /// one. The window was analyzed with the labels the note defined before the edit.
    private func redefinesFootnotes(_ window: Window, replacing old: ClosedRange<Int>) -> Bool {
        let removed = regions[old].flatMap(\.footnotes)
        let added = window.regions.flatMap(\.footnotes)
        guard removed != added else { return false }
        return Set(Self.recount(definedFootnotes, removing: removed, adding: added).keys) != Set(definedFootnotes.keys)
    }

    private static func recount(_ counts: [String: Int], removing removed: [String], adding added: [String]) -> [String: Int] {
        var counts = counts
        for key in removed {
            counts[key, default: 0] -= 1
            if counts[key] == 0 { counts[key] = nil }
        }
        for key in added {
            counts[key, default: 0] += 1
        }
        return counts
    }

    // MARK: Results

    /// The analysis of the whole note, as `LivePreview.analyze` gives it.
    public var preview: LivePreview {
        preview(ofRegions: regions.indices)
    }

    /// The analysis of the blocks that overlap `range`, in the order `LivePreview.analyze` lists it.
    /// A range `update` returned gets exactly the blocks it re-analyzed.
    public func preview(in range: NSRange) -> LivePreview {
        preview(ofRegions: regionIndices(overlapping: range))
    }

    /// The analysis of the blocks whose hidden syntax shows or hides as the caret or selection moves
    /// between `selections`.
    public func preview(touching selections: [NSRange]) -> LivePreview {
        preview(ofRegions: regionIndices(touching: selections))
    }

    /// The Markdown links and images, whole, in the blocks `preview(touching:)` covers. Unlike the preview's embeds,
    /// they include the images in a table.
    public func markdownLinks(touching selections: [NSRange]) -> [NSRange] {
        regionIndices(touching: selections).flatMap { index in
            regions[index].markdownLinks.map { $0.offset(by: regions[index].start) }
        }
    }

    /// The blocks that overlap `range`, as for drawing.
    public func blocks(in range: NSRange) -> [LivePreview.Block] {
        regionIndices(overlapping: range).flatMap { index in
            regions[index].blocks.map { $0.offset(by: regions[index].start) }
        }
    }

    /// The frontmatter's hidden syntax, which folds it away until the caret enters it.
    public var frontmatter: LivePreview.HiddenSyntax? {
        guard let region = regions.first, region.blocks.first?.kind == .frontmatter else { return nil }
        // Its syntax comes first, and the first region starts at 0.
        return region.hidden.first
    }

    /// Same as `LivePreview.snappedCaret(_:movingBackward:leaving:)`.
    public func snappedCaret(
        _ location: Int, movingBackward: Bool, leaving isHidden: (LivePreview.HiddenSyntax) -> Bool = { _ in false }
    ) -> Int {
        var caret = location
        var backward = movingBackward
        // Markers can nest (`> - [ ] `), so keep snapping until the caret settles.
        for _ in 0..<8 {
            guard let index = region(containing: caret) else { break }
            let region = regions[index]
            guard let marker = region.hidden.lazy.map({ $0.offset(by: region.start) })
                .first(where: { $0.range.contains(caret) && $0.keepsCaretOut(isHidden) })?.range else { break }
            backward = backward && marker.location > 0
            caret = backward ? marker.location - 1 : NSMaxRange(marker)
        }
        return caret
    }

    /// Same as `LivePreview.isInsideCode(_:)`.
    public func isInsideCode(_ location: Int) -> Bool {
        guard let index = region(containing: location) else { return false }
        let relative = location - regions[index].start
        return regions[index].blocks.contains { block in
            switch block.kind {
            case .codeBlock, .frontmatter: relative >= block.range.location && relative < NSMaxRange(block.range)
            default: false
            }
        }
    }

    /// Whether `location` is inside a formula, dollar signs included.
    public func isInsideMath(_ location: Int) -> Bool {
        guard let index = region(containing: location) else { return false }
        let relative = location - regions[index].start
        return regions[index].math.contains { NSLocationInRange(relative, $0.range) }
    }

    /// Same as `LivePreview.isInsideTable(_:)`.
    public func isInsideTable(_ location: Int) -> Bool {
        guard let index = region(containing: location) else { return false }
        let relative = location - regions[index].start
        return regions[index].blocks.contains { $0.kind == .table && relative >= $0.range.location && relative < NSMaxRange($0.range) }
    }

    private func preview(ofRegions indices: some Sequence<Int>) -> LivePreview {
        var styles: [SyntaxSpan] = [], inlineStyles: [SyntaxSpan] = []
        var markers: [SyntaxSpan] = [], inlineMarkers: [SyntaxSpan] = []
        var hidden: [LivePreview.HiddenSyntax] = [], inlineHidden: [LivePreview.HiddenSyntax] = []
        var blocks: [LivePreview.Block] = []
        var links: [LivePreview.Link] = [], inlineLinks: [LivePreview.Link] = []
        var embeds: [LivePreview.EmbedSpan] = [], inlineEmbeds: [LivePreview.EmbedSpan] = []
        var math: [LivePreview.MathSpan] = [], mathHidden: [LivePreview.HiddenSyntax] = []
        for index in indices {
            let region = regions[index]
            let start = region.start
            styles += region.spans.map { $0.offset(by: start) }
            inlineStyles += region.inlineSpans.map { $0.offset(by: start) }
            markers += region.markers.map { $0.offset(by: start) }
            inlineMarkers += region.inlineMarkers.map { $0.offset(by: start) }
            hidden += region.hidden.map { $0.offset(by: start) }
            inlineHidden += region.inlineHidden.map { $0.offset(by: start) }
            blocks += region.blocks.map { $0.offset(by: start) }
            links += region.links.map { $0.offset(by: start) }
            inlineLinks += region.inlineLinks.map { $0.offset(by: start) }
            embeds += region.embeds.map { $0.mapRanges { $0.offset(by: start) } }
            inlineEmbeds += region.inlineEmbeds.map { $0.mapRanges { $0.offset(by: start) } }
            math += region.math.map { $0.offset(by: start) }
            mathHidden += region.mathHidden.map { $0.offset(by: start) }
        }
        return LivePreview(
            styles: styles + inlineStyles + markers + inlineMarkers,
            hidden: hidden + inlineHidden + mathHidden,
            blocks: blocks,
            links: links + inlineLinks,
            embeds: embeds + inlineEmbeds,
            math: math
        )
    }

    // MARK: Regions

    private struct Region {
        var start: Int
        var length: Int
        var end: Int { start + length }
        /// Everything below is relative to `start`, so the region can move without being touched. Each kind comes
        /// in two parts, which `LivePreview.analyze` lists apart: what the Markdown parse found, then the
        /// wikilinks, tags, bare URLs and comments.
        var spans: [SyntaxSpan] = []
        var markers: [SyntaxSpan] = []
        var hidden: [LivePreview.HiddenSyntax] = []
        var blocks: [LivePreview.Block] = []
        var links: [LivePreview.Link] = []
        var inlineSpans: [SyntaxSpan] = []
        var inlineMarkers: [SyntaxSpan] = []
        var inlineHidden: [LivePreview.HiddenSyntax] = []
        var inlineLinks: [LivePreview.Link] = []
        /// Markdown images, then wikilink embeds.
        var embeds: [LivePreview.EmbedSpan] = []
        var inlineEmbeds: [LivePreview.EmbedSpan] = []
        /// The labels of what may be link reference definitions, by `labelKey`.
        var definitions: [String] = []
        /// The footnote labels it defines, by `Footnotes.key(of:)`.
        var footnotes: [String] = []
        /// The formulas, and the syntax they hide, which `LivePreview.analyze` lists after everything else.
        var math: [LivePreview.MathSpan] = []
        var mathHidden: [LivePreview.HiddenSyntax] = []
        /// Markdown links and images, whole, which a paste checks (see `markdownLinks(touching:)`).
        var markdownLinks: [NSRange] = []

        /// The region with `transform` applied to every range in its results.
        func mapRanges(_ transform: (NSRange) -> NSRange) -> Region {
            func spans(_ spans: [SyntaxSpan]) -> [SyntaxSpan] {
                spans.map { SyntaxSpan(range: transform($0.range), role: $0.role) }
            }
            func hidden(_ hidden: [LivePreview.HiddenSyntax]) -> [LivePreview.HiddenSyntax] {
                hidden.map { $0.mapRanges(transform) }
            }
            func links(_ links: [LivePreview.Link]) -> [LivePreview.Link] {
                links.map { .init(range: transform($0.range), target: $0.target) }
            }
            var region = self
            region.spans = spans(self.spans)
            region.markers = spans(markers)
            region.inlineSpans = spans(inlineSpans)
            region.inlineMarkers = spans(inlineMarkers)
            region.hidden = hidden(self.hidden)
            region.inlineHidden = hidden(inlineHidden)
            region.blocks = blocks.map { .init(kind: $0.kind, range: transform($0.range), markerRange: transform($0.markerRange), depth: $0.depth) }
            region.links = links(self.links)
            region.inlineLinks = links(inlineLinks)
            region.embeds = embeds.map { $0.mapRanges(transform) }
            region.inlineEmbeds = inlineEmbeds.map { $0.mapRanges(transform) }
            region.math = math.map { $0.mapRanges(transform) }
            region.mathHidden = hidden(mathHidden)
            region.markdownLinks = markdownLinks.map(transform)
            return region
        }
    }

    /// The first region for which `isPast` holds, for a condition that turns true once along the note and
    /// stays true. `regions.count` when there's none.
    private func firstRegion(where isPast: (Region) -> Bool) -> Int {
        var low = 0
        var high = regions.count
        while low < high {
            let middle = (low + high) / 2
            if isPast(regions[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }

    private func regionIndices(touching selections: [NSRange]) -> IndexSet {
        // A selection touches syntax that starts right at its end, so it counts one character more.
        selections.reduce(into: IndexSet()) { indices, selection in
            indices.insert(integersIn: regionIndices(overlapping: NSRange(location: selection.location, length: selection.length + 1)))
            // A caret at the very end of the note is still on its last block.
            if selection.location >= length, !regions.isEmpty {
                indices.insert(regions.count - 1)
            }
        }
    }

    private func regionIndices(overlapping range: NSRange) -> Range<Int> {
        let upper = max(NSMaxRange(range), range.location + 1)
        let first = firstRegion { $0.end > range.location }
        let last = firstRegion { $0.start >= upper }
        return first..<max(first, last)
    }

    private func region(containing location: Int) -> Int? {
        let index = firstRegion { $0.end > location }
        return index < regions.count && regions[index].start <= location ? index : nil
    }

    /// A note whose first line is `---` but that has no closing fence gets frontmatter as soon as an edit anywhere
    /// makes a line of `---`.
    private func mayCloseFrontmatter(_ text: NSString, _ edit: Edit) -> Bool {
        guard frontmatter == nil, text.hasPrefix("---") else { return false }
        let firstLineEnd = text.rangeOfCharacter(from: .newlines).location
        guard Self.isFence(text.substring(to: firstLineEnd == NSNotFound ? text.length : firstLineEnd)) else { return false }
        // The line after the edit counts too: a line break typed right before `---` leaves it on a line of its own.
        let edited = NSRange(location: edit.range.location, length: min(edit.range.length + 1, text.length - edit.range.location))
        var makesFence = false
        text.enumerateSubstrings(in: text.lineRange(for: edited), options: .byLines) { line, _, _, stop in
            if let line, Self.isFence(line) {
                makesFence = true
                stop.pointee = true
            }
        }
        return makesFence
    }

    // MARK: Analysis

    private struct Window {
        /// Starting from the window's start.
        var regions: [Region]
        /// Where the parse started a top-level block or list item, which can begin a region.
        var blockStarts: Set<Int>
        /// The window opens a frontmatter that it doesn't close, so the fence that closes it may come later.
        var frontmatterRunsPast: Bool
        /// The formulas it found may hang on text outside it (see `MathScanner.spans`).
        var mathSettled: Bool
    }

    /// Parses `range`, which has to start where a block starts, and splits it into regions. `footnotes` are the
    /// footnote labels the note defines, or `nil` to take the ones `range` defines, when it holds the whole note.
    private static func analyze(_ text: NSString, in range: NSRange, footnotes: Set<String>?) -> Window {
        var string = text.substring(with: range)
        // A native string, since the parse and the source map walk it character by character.
        string.makeContiguousUTF8()
        let nsString = string as NSString
        let atNoteStart = range.location == 0
        let note = ParsedNote(string, detectsFrontmatter: atNoteStart, readsMath: true)
        // A comment depends on the lines before it, so none may cross into another region: a region then starts
        // outside every comment, and its analysis holds on its own.
        let comments = note.comments()
        let commentRanges = comments.map { NSRange($0, in: string) }
        let commentLookup = CommentRanges(ranges: commentRanges.map { $0.location..<NSMaxRange($0) })
        // The same goes for a formula, which a `$$` block can stretch over blank lines.
        let mathLookup = CommentRanges(ranges: note.math.map { NSRange($0.range, in: string) }.map { $0.location..<NSMaxRange($0) })

        struct Segment {
            var start: Int
            var markups: [Markup] = []
        }
        var segments = [Segment(start: 0)]
        var blockStarts: Set<Int> = []
        // cmark leaves the source range off the paragraph a table splits from, so where the block after it
        // starts isn't known for sure and it stays in the same region.
        var previousHasRange = true
        // How far the markup placed so far reaches. cmark ends a setext heading, and a fenced code block that its
        // list item or quote closes, on the line after it, and some inline ranges land past their line, so a
        // block can reach into the next one. A region only starts where nothing before it reaches.
        var reach = string.startIndex
        func place(_ markup: Markup) {
            let extent = Self.extent(of: markup, in: note.map)
            if let ownRange = note.map.range(of: markup) {
                let lineStart = note.map.lineStart(of: ownRange.lowerBound)
                let offset = string.utf16.distance(from: string.startIndex, to: lineStart)
                if previousHasRange, reach <= lineStart, (extent?.lowerBound ?? lineStart) >= lineStart,
                   offset > segments[segments.count - 1].start, !commentLookup.isInside(offset), !mathLookup.isInside(offset) {
                    blockStarts.insert(offset)
                    segments.append(Segment(start: offset))
                }
                previousHasRange = true
            } else {
                previousHasRange = false
            }
            if let extent, extent.upperBound > reach {
                reach = extent.upperBound
            }
            segments[segments.count - 1].markups.append(markup)
        }
        for child in note.document.children {
            if child is ListItemContainer {
                child.children.forEach(place)
            } else {
                place(child)
            }
        }

        let inline = InlineScanner.matches(in: string)
        let inlineRanges = inline.map { NSRange($0.range, in: string) }
        // A wikilink can run across a lone CR line break, which keeps its two lines in one region.
        var merged: [Segment] = []
        var nextMatch = 0
        for segment in segments {
            while nextMatch < inlineRanges.count, NSMaxRange(inlineRanges[nextMatch]) <= segment.start {
                nextMatch += 1
            }
            if !merged.isEmpty, nextMatch < inlineRanges.count, inlineRanges[nextMatch].location < segment.start {
                merged[merged.count - 1].markups += segment.markups
            } else {
                merged.append(segment)
            }
        }

        let footnoteLabels = Footnotes.DefinitionLabels(in: note, comments: comments)
        let definedFootnotes = merged.map { footnoteLabels.keys(in: $0.markups) }
        let footnotes = footnotes ?? Set(definedFootnotes.joined())

        var regions: [Region] = []
        var matchIndex = 0
        var commentIndex = 0
        var mathIndex = 0
        for (index, segment) in merged.enumerated() {
            let end = index + 1 < merged.count ? merged[index + 1].start : nsString.length
            var matches: [InlineMatch] = []
            while matchIndex < inline.count, inlineRanges[matchIndex].location < end {
                matches.append(inline[matchIndex])
                matchIndex += 1
            }
            var regionComments: [Range<String.Index>] = []
            while commentIndex < comments.count, commentRanges[commentIndex].location < end {
                regionComments.append(comments[commentIndex])
                commentIndex += 1
            }
            var regionMath: [MathSpan] = []
            while mathIndex < note.math.count, NSRange(note.math[mathIndex].range, in: string).location < end {
                regionMath.append(note.math[mathIndex])
                mathIndex += 1
            }

            var analyzer = Analyzer(note: note, comments: commentRanges, footnotes: footnotes)
            var collector = SpanCollector(text: string, map: note.map, comments: comments, math: note.math, footnotes: footnotes)
            if index == 0, let frontmatter = note.frontmatter {
                analyzer.addFrontmatter(frontmatter)
                collector.addFrontmatter(frontmatter)
            }
            for markup in segment.markups {
                analyzer.visit(markup, listDepth: 0, quoteDepth: 0)
                collector.visit(markup)
            }
            let parsed = (
                hidden: analyzer.hidden.count, links: analyzer.links.count, embeds: analyzer.embeds.count,
                spans: collector.spans.count, markers: collector.markers.count
            )
            analyzer.addInlineLinks(matches)
            analyzer.addMath(regionMath)
            collector.addObsidianSyntax(matches, comments: regionComments)

            let offset = -segment.start
            var region = Region(start: segment.start, length: end - segment.start)
            region.spans = collector.spans[..<parsed.spans].map { $0.offset(by: offset) }
            region.inlineSpans = collector.spans[parsed.spans...].map { $0.offset(by: offset) }
            region.markers = collector.markers[..<parsed.markers].map { $0.offset(by: offset) }
            region.inlineMarkers = collector.markers[parsed.markers...].map { $0.offset(by: offset) }
            region.hidden = analyzer.hidden[..<parsed.hidden].map { $0.offset(by: offset) }
            region.inlineHidden = analyzer.hidden[parsed.hidden...].map { $0.offset(by: offset) }
            region.blocks = analyzer.blocks.map { $0.offset(by: offset) }
            region.links = analyzer.links[..<parsed.links].map { $0.offset(by: offset) }
            region.inlineLinks = analyzer.links[parsed.links...].map { $0.offset(by: offset) }
            region.embeds = analyzer.embeds[..<parsed.embeds].map { $0.mapRanges { $0.offset(by: offset) } }
            region.inlineEmbeds = analyzer.embeds[parsed.embeds...].map { $0.mapRanges { $0.offset(by: offset) } }
            region.math = analyzer.math.map { $0.offset(by: offset) }
            region.mathHidden = analyzer.mathHidden.map { $0.offset(by: offset) }
            region.markdownLinks = collector.linkRanges.map { NSRange($0, in: string).offset(by: offset) }
            // Where nothing defines a link. Only whole blocks: cmark places what's inside a paragraph that opens with
            // a definition as if the definition were still there, so inline code can land on it.
            var excluded: [NSRange] = []
            if index == 0, let frontmatter = note.frontmatter {
                excluded.append(NSRange(frontmatter.blockRange, in: string))
            }
            for markup in segment.markups {
                collectCodeAndHTML(in: markup, map: note.map, text: nsString, into: &excluded)
            }
            region.definitions = definitionLabels(in: nsString, range: NSRange(location: segment.start, length: end - segment.start), excluding: excluded)
            region.footnotes = definedFootnotes[index]
            regions.append(region)
        }

        return Window(
            regions: regions,
            blockStarts: blockStarts,
            frontmatterRunsPast: atNoteStart && note.frontmatter == nil && opensFrontmatter(string),
            mathSettled: note.mathSettled
        )
    }

    /// The lines of the code and HTML blocks in `markup`.
    private static func collectCodeAndHTML(in markup: Markup, map: SourceMap, text: NSString, into ranges: inout [NSRange]) {
        if markup is CodeBlock || markup is HTMLBlock {
            if let range = map.range(of: markup) {
                ranges.append(text.lineRange(for: NSRange(range, in: map.text)))
            }
            return
        }
        for child in markup.children where child is BlockMarkup {
            collectCodeAndHTML(in: child, map: map, text: text, into: &ranges)
        }
    }

    /// Where `markup` and everything inside it start and end.
    private static func extent(of markup: Markup, in map: SourceMap) -> Range<String.Index>? {
        var extent = map.range(of: markup)
        guard markup.childrenHaveSourceRanges else { return extent }
        for child in markup.children {
            guard let inner = Self.extent(of: child, in: map) else { continue }
            extent = extent.map { min($0.lowerBound, inner.lowerBound)..<max($0.upperBound, inner.upperBound) } ?? inner
        }
        return extent
    }

    /// Whether a wikilink may run across the line break that ends right before `location`: a `[[` before it and
    /// a `]]` after it, with no bracket in between and no LF but the one in a CRLF. Its pattern treats CR and CRLF
    /// as ordinary characters.
    private static func wikiLinkMayCross(_ text: NSString, at location: Int) -> Bool {
        guard location > 0, location < text.length else { return false }
        func isStop(_ index: Int) -> Bool {
            switch text.character(at: index) {
            case Code.openingBracket, Code.closingBracket: true
            case Code.lineFeed: index == 0 || text.character(at: index - 1) != Code.carriageReturn
            default: false
            }
        }
        var before = location - 1
        while before >= 0, !isStop(before) {
            before -= 1
        }
        guard before > 0, text.character(at: before) == Code.openingBracket, text.character(at: before - 1) == Code.openingBracket else { return false }
        var after = location
        while after < text.length, !isStop(after) {
            after += 1
        }
        return after + 1 < text.length && text.character(at: after) == Code.closingBracket && text.character(at: after + 1) == Code.closingBracket
    }

    /// Where the first line from `location` on that `Frontmatter.find` takes for a fence starts. Only lines
    /// holding `---` are looked at, so this skims the rest of a note without parsing it.
    private static func frontmatterFence(in text: NSString, from location: Int) -> Int? {
        func isLineBreak(_ character: unichar) -> Bool { character == 0x0A || character == 0x0D }
        var searchStart = location
        while searchStart < text.length {
            let found = text.range(of: "---", options: .literal, range: NSRange(location: searchStart, length: text.length - searchStart))
            guard found.location != NSNotFound else { return nil }
            var lineStart = found.location
            while lineStart > location, !isLineBreak(text.character(at: lineStart - 1)) {
                lineStart -= 1
            }
            var lineEnd = NSMaxRange(found)
            while lineEnd < text.length, !isLineBreak(text.character(at: lineEnd)) {
                lineEnd += 1
            }
            if isFence(text.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))) {
                return lineStart
            }
            searchStart = lineEnd
        }
        return nil
    }

    private static func opensFrontmatter(_ text: String) -> Bool {
        text.hasPrefix("---") && isFence(String(text.prefix { !$0.isLineBreak }))
    }

    /// Same test as `Frontmatter.find` uses for its fences.
    private static func isFence(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == "---"
    }

    /// The labels, by `labelKey`, of what may be link reference definitions in `range`: a label that opens a line,
    /// after nothing but indentation and the marks of quotes, lists and tasks, then `:` and a destination with
    /// nothing after it on its line but maybe a title. A label inside `excluded` (code, HTML, frontmatter) defines
    /// nothing, unless it's on the last line there: cmark ends a fenced code block that its list item or quote
    /// closes on the line after it. When unsure, a candidate counts.
    static func definitionLabels(in text: NSString, range: NSRange, excluding excluded: [NSRange] = []) -> [String] {
        var labels: [String] = []
        var searchRange = range
        while searchRange.length > 0 {
            let found = text.range(of: "]:", options: .literal, range: searchRange)
            guard found.location != NSNotFound else { break }
            if let opening = labelOpening(in: text, closingAt: found.location, lowerBound: range.location),
               !isFootnoteLabel(text.substring(with: NSRange(location: opening + 1, length: found.location - opening - 1))),
               !excluded.contains(where: { NSLocationInRange(opening, $0) && NSMaxRange(text.lineRange(for: NSRange(location: opening, length: 0))) < NSMaxRange($0) }),
               hasDestination(in: text, from: NSMaxRange(found)) {
                labels.append(labelKey(text.substring(with: NSRange(location: opening + 1, length: found.location - opening - 1))))
            }
            searchRange = NSRange(location: found.location + 1, length: NSMaxRange(range) - found.location - 1)
        }
        return labels
    }

    /// The keys of every bracketed text in `range` that could name a link reference. A label holds no unescaped
    /// brackets, so only the innermost pairs count.
    static func referenceLabels(in text: NSString, range: NSRange) -> Set<String> {
        var labels: Set<String> = []
        var opening: Int?
        var index = range.location
        while index < NSMaxRange(range) {
            switch text.character(at: index) {
            case Code.backslash:
                index += 1
            case Code.openingBracket:
                opening = index
            case Code.closingBracket:
                if let start = opening, index - start <= 1000 {
                    let label = text.substring(with: NSRange(location: start + 1, length: index - start - 1))
                    if !isFootnoteLabel(label) {
                        labels.insert(labelKey(label))
                    }
                }
                opening = nil
            default:
                break
            }
            index += 1
        }
        return labels
    }

    /// A footnote's label, `^` and no spaces. The parse never reads `[^label]:` as a definition when it opens a line
    /// (see `Footnotes.neutralizingDefinitions`), so a reference to one needs no definition from elsewhere.
    private static func isFootnoteLabel(_ label: String) -> Bool {
        label.count > 1 && label.hasPrefix("^") && !label.contains(where: \.isWhitespace)
    }

    /// A key at least as loose as CommonMark's label matching (case folding, any run of whitespace as one
    /// space), so two labels it matches always share a key.
    static func labelKey(_ label: String) -> String {
        label.uppercased().lowercased()
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
    }

    /// Where the `[` that opens the label ending at `closing` is, if it opens its line.
    private static func labelOpening(in text: NSString, closingAt closing: Int, lowerBound: Int) -> Int? {
        // A label holds at most 999 characters and no unescaped brackets.
        var index = closing - 1
        while index >= max(lowerBound, closing - 1000) {
            let character = text.character(at: index)
            if character == Code.openingBracket || character == Code.closingBracket, !isEscaped(text, at: index, lowerBound: lowerBound) {
                guard character == Code.openingBracket else { return nil }
                var before = index - 1
                while before >= lowerBound, let scalar = Unicode.Scalar(text.character(at: before)), scalar != "\n", scalar != "\r" {
                    guard containerMarks.contains(scalar) else { return nil }
                    before -= 1
                }
                return index
            }
            index -= 1
        }
        return nil
    }

    /// Whether a link destination follows the `]:` that ends before `location`, the way CommonMark reads a
    /// definition: on the same line or the next, then nothing else on its line but maybe a title. So
    /// `[^1]: A footnote.` has none. True when unsure.
    private static func hasDestination(in text: NSString, from location: Int) -> Bool {
        var index = location
        @discardableResult func skipSpaces() -> Int {
            let start = index
            while index < text.length, text.character(at: index) == Code.space || text.character(at: index) == Code.tab {
                index += 1
            }
            return index - start
        }
        func isLineEnd(_ character: unichar) -> Bool { character == Code.lineFeed || character == Code.carriageReturn }

        skipSpaces()
        if index < text.length, isLineEnd(text.character(at: index)) {
            let isCRLF = text.character(at: index) == Code.carriageReturn && index + 1 < text.length && text.character(at: index + 1) == Code.lineFeed
            index += isCRLF ? 2 : 1
            skipSpaces()
        }
        guard index < text.length else { return true }
        guard !isLineEnd(text.character(at: index)) else { return false }

        if text.character(at: index) == Code.lessThan {
            // `<…>` on one line, with no other unescaped `<` inside.
            index += 1
            while true {
                guard index < text.length else { return false }
                let character = text.character(at: index)
                if character == Code.greaterThan { break }
                if character == Code.lessThan || isLineEnd(character) { return false }
                index += character == Code.backslash ? 2 : 1
            }
            index += 1
        } else {
            // Anything up to a space or a control character.
            let start = index
            while index < text.length, text.character(at: index) > Code.space, text.character(at: index) != Code.delete {
                index += 1
            }
            guard index > start else { return false }
        }

        let spaces = skipSpaces()
        guard index < text.length else { return true }
        let next = text.character(at: index)
        if isLineEnd(next) || next < Code.space { return true }
        return spaces > 0 && (next == Code.quote || next == Code.apostrophe || next == Code.openingParenthesis)
    }

    private static func isEscaped(_ text: NSString, at index: Int, lowerBound: Int) -> Bool {
        var backslashes = 0
        var before = index - 1
        while before >= lowerBound, text.character(at: before) == Code.backslash {
            backslashes += 1
            before -= 1
        }
        return backslashes % 2 == 1
    }

    private static let containerMarks = CharacterSet(charactersIn: " \t>-+*.)0123456789[]xX")
}

private enum Code {
    static let openingBracket = UInt16(UInt8(ascii: "["))
    static let closingBracket = UInt16(UInt8(ascii: "]"))
    static let backslash = UInt16(UInt8(ascii: "\\"))
    static let lessThan = UInt16(UInt8(ascii: "<"))
    static let greaterThan = UInt16(UInt8(ascii: ">"))
    static let quote = UInt16(UInt8(ascii: "\""))
    static let apostrophe = UInt16(UInt8(ascii: "'"))
    static let openingParenthesis = UInt16(UInt8(ascii: "("))
    static let space = UInt16(UInt8(ascii: " "))
    static let tab = UInt16(UInt8(ascii: "\t"))
    static let lineFeed = UInt16(UInt8(ascii: "\n"))
    static let carriageReturn = UInt16(UInt8(ascii: "\r"))
    static let delete = UInt16(0x7F)
}

private extension NSRange {
    func offset(by delta: Int) -> NSRange {
        NSRange(location: location + delta, length: length)
    }
}

private extension SyntaxSpan {
    func offset(by delta: Int) -> SyntaxSpan {
        SyntaxSpan(range: range.offset(by: delta), role: role)
    }
}

private extension LivePreview.HiddenSyntax {
    func offset(by delta: Int) -> Self {
        mapRanges { $0.offset(by: delta) }
    }
}

private extension LivePreview.Block {
    func offset(by delta: Int) -> Self {
        Self(kind: kind, range: range.offset(by: delta), markerRange: markerRange.offset(by: delta), depth: depth)
    }
}

private extension LivePreview.Link {
    func offset(by delta: Int) -> Self {
        Self(range: range.offset(by: delta), target: target)
    }
}
