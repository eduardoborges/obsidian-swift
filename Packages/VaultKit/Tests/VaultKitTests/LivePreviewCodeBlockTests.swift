import Foundation
import Testing
@testable import VaultKit

/// A ```base block, which the editor draws as the base's table in place of its text.
@Suite struct LivePreviewCodeBlockTests {
    let note = "Antes\n```base\nviews:\n  - type: table\n    name: T\n```\nDepois\n"

    private func range(of text: String, in note: String) -> NSRange {
        (note as NSString).range(of: text)
    }

    @Test func hidesABaseBlockBehindItsDrawing() throws {
        let preview = LivePreview.analyze(note)
        let span = try #require(preview.renderedCodeBlocks.first)
        let block = NSRange(location: 6, length: (note as NSString).length - 6 - "Depois\n".utf16.count)
        #expect(span.range == block)
        #expect(span.opening == range(of: "```base\n", in: note))
        #expect(span.language == "base")

        // The opening line stays for the drawing, and the rest folds away, until the caret goes in.
        let hidden = preview.hidden.filter { $0.revealRange == block }
        #expect(hidden.map(\.range) == [span.opening, NSRange(location: NSMaxRange(span.opening), length: NSMaxRange(block) - NSMaxRange(span.opening))])
        #expect(hidden.map(\.foldsLines) == [false, true])
        #expect(hidden.allSatisfy { $0.isHidden(for: NSRange(location: 2, length: 0)) })
        #expect(hidden.allSatisfy { $0.isHidden(for: NSRange(location: NSMaxRange(block), length: 0)) })
        #expect(hidden.allSatisfy { !$0.isHidden(for: NSRange(location: block.location, length: 0)) })
        #expect(preview.isInsideCode(block.location + 10))
    }

    @Test func drawsAQueryBlockInPlaceOfItsText() throws {
        let note = "```query\ntag:#livro\n```\n"
        let span = try #require(LivePreview.analyze(note).renderedCodeBlocks.first)
        #expect(span.language == "query")
        #expect(span.code(in: note as NSString) == "tag:#livro\n")
    }

    @Test func leavesOtherCodeBlocksAsCode() {
        let preview = LivePreview.analyze("```swift\nlet a = 1\n```\n    base\n> ```base\n> views: []\n> ```\n")
        #expect(preview.renderedCodeBlocks.isEmpty)
        #expect(preview.hidden.first?.foldsLines == true)
    }

    @Test func readsTheCodeBetweenTheFences() throws {
        let span = try #require(LivePreview.analyze(note).renderedCodeBlocks.first)
        #expect(span.code(in: note as NSString) == "views:\n  - type: table\n    name: T\n")

        // An indented fence takes its indentation off the lines, and a block nothing closes runs to the end.
        let indented = "  ```base\n  views:\n    - type: table\n  ```\n"
        let indentedSpan = try #require(LivePreview.analyze(indented).renderedCodeBlocks.first)
        #expect(indentedSpan.code(in: indented as NSString) == "views:\n  - type: table\n")
        let open = "```base\nviews: []"
        let openSpan = try #require(LivePreview.analyze(open).renderedCodeBlocks.first)
        #expect(openSpan.code(in: open as NSString) == "views: []\n")
    }

    @Test func placesTheCaretAroundTheBlock() throws {
        let text = note as NSString
        let span = try #require(LivePreview.analyze(note).renderedCodeBlocks.first)
        #expect(span.editingCaret == NSMaxRange(span.opening))
        #expect(span.exit(forward: true, in: text) == .caret(NSMaxRange(span.range)))
        #expect(span.exit(forward: false, in: text) == .caret(5))

        // Typing with the widget selected starts a line under the block.
        let edit = span.insertion(in: text)
        #expect(edit.range == NSRange(location: NSMaxRange(span.range) - 1, length: 0))
        #expect(edit.replacement == "\n")
        #expect(edit.caret == NSMaxRange(span.range))

        // At the edges of the note there's nowhere to go.
        let alone = "```base\nviews: []\n```"
        let aloneSpan = try #require(LivePreview.analyze(alone).renderedCodeBlocks.first)
        #expect(aloneSpan.exit(forward: true, in: alone as NSString) == .none)
        #expect(aloneSpan.exit(forward: false, in: alone as NSString) == .none)
        let afterFrontmatter = "---\na: 1\n---\n```base\nviews: []\n```\n"
        let underFrontmatter = try #require(LivePreview.analyze(afterFrontmatter).renderedCodeBlocks.first)
        #expect(underFrontmatter.exit(forward: false, in: afterFrontmatter as NSString) == .none)
    }

    /// A block typed at the end of the note keeps the caret at its very end, where its text has to stay in sight.
    @Test func showsABlockWithTheCaretAtTheEndOfTheNote() throws {
        func shown(_ note: String, caret: Int) -> Bool {
            let preview = LivePreview.analyze(note)
            guard let block = preview.renderedCodeBlocks.first?.range else { return false }
            let syntax = preview.hidden.filter { NSLocationInRange($0.range.location, block) }
            return !syntax.isEmpty && syntax.allSatisfy { !$0.isHidden(for: NSRange(location: caret, length: 0)) }
        }
        // Nothing closes the block, so what's typed next goes into it, blank lines included.
        let open = "Antes\n```base\nviews:"
        #expect(shown(open, caret: (open as NSString).length))
        #expect(shown("Antes\n```base\n", caret: 14))
        #expect(shown("Antes\n```base", caret: 13))
        #expect(shown("Antes\n```base\nviews:\n\n", caret: 22))
        #expect(shown("Antes\n```base\n\n\n", caret: 16))
        // The caret is on the closing fence's line.
        let closed = "Antes\n```base\nviews: []\n```"
        #expect(shown(closed, caret: (closed as NSString).length))
        // Past the closing fence's line break the caret is under the block, which shows its drawing.
        #expect(!shown(closed + "\n", caret: (closed as NSString).length + 1))
        #expect(!shown(note, caret: (note as NSString).range(of: "Depois").location))

        // Typing with the widget of an open block selected lands in the block, which shows its text.
        let span = try #require(LivePreview.analyze(open).renderedCodeBlocks.first)
        let edit = span.insertion(in: open as NSString)
        let typed = (open as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(shown(typed, caret: try #require(edit.caret)))
    }

    /// The editor reveals syntax from the blocks the caret touches, and a caret at the very end of the note touches
    /// the last one.
    @Test func trackerFindsTheLastBlockForACaretAtTheEnd() {
        let text = NSMutableString(string: "Antes\n\n```base\nviews:")
        let tracker = LivePreviewTracker(text)
        // Typing at the end, blank lines first, as when the block is being written.
        for typed in ["", "\n", "\n", "x", "\n"] {
            if !typed.isEmpty {
                text.append(typed)
                tracker.update(text, after: .init(range: NSRange(location: text.length - 1, length: 1), changeInLength: 1))
            }
            let full = LivePreview.analyze(text as String)
            #expect(tracker.preview == full, "after \(typed.debugDescription)")
            let caret = NSRange(location: text.length, length: 0)
            let revealed = full.hidden.filter { !$0.isHidden(for: caret) }
            #expect(!revealed.isEmpty, "after \(typed.debugDescription)")
            #expect(revealed.allSatisfy(tracker.preview(touching: [caret]).hidden.contains), "after \(typed.debugDescription)")
        }
    }

    /// Typing in a base block, or opening and closing one, keeps the tracker in step with a full analysis.
    @Test(arguments: 0..<6)
    func trackerAgreesAroundBaseBlocks(seed: UInt64) throws {
        var random = SeededRandom(seed: seed)
        let base = "```base\nviews:\n  - type: table\n    name: T\n```\n"
        var start = ""
        for _ in 0..<30 {
            start += random.next(upTo: 4) == 0 ? base : random.pick(NoteFuzz.pieces)
        }
        let text = NSMutableString(string: start)
        let tracker = LivePreviewTracker(text)
        try #require(tracker.preview == LivePreview.analyze(text as String))

        var history: [String] = []
        for step in 0..<40 {
            let edit: LivePreviewTracker.Edit
            if random.next(upTo: 4) == 0 {
                // Types inside a base block, or opens a new one.
                let blocks = LivePreview.analyze(text as String).renderedCodeBlocks
                if let block = blocks.isEmpty ? nil : blocks[random.next(upTo: blocks.count)], random.next(upTo: 2) == 0 {
                    let location = NSMaxRange(block.opening) + random.next(upTo: max(block.range.length - block.opening.length, 1))
                    let typed = random.pick(["x", "\n", " ", "`"])
                    text.replaceCharacters(in: NSRange(location: min(location, text.length), length: 0), with: typed)
                    edit = LivePreviewTracker.Edit(range: NSRange(location: min(location, text.length - 1), length: 1), changeInLength: 1)
                    history.append("typed \(typed.debugDescription) at \(location)")
                } else {
                    let location = (text as NSString).lineRange(for: NSRange(location: random.next(upTo: text.length + 1), length: 0)).location
                    text.replaceCharacters(in: NSRange(location: location, length: 0), with: "```base\n")
                    edit = LivePreviewTracker.Edit(range: NSRange(location: location, length: 8), changeInLength: 8)
                    history.append("opened a base block at \(location)")
                }
            } else {
                edit = NoteFuzz.edit(text, using: &random, history: &history)
            }
            let updated = tracker.update(text, after: edit)
            let full = LivePreview.analyze(text as String)
            let context = "seed \(seed), step \(step), \(history.suffix(3))"
            try #require(tracker.preview == full, Comment(rawValue: context))
            // The restyle relies on these checks too.
            let checks = LivePreviewTrackerTests()
            checks.expectSlice(tracker.preview(in: updated), of: full, coversExactly: updated, context)
            checks.expectQueriesMatch(tracker, full, length: text.length, using: &random, context)
        }
    }
}
