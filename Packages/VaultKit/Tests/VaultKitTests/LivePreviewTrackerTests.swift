import Foundation
import Testing
@testable import VaultKit

@Suite struct LivePreviewTrackerTests {
    /// Applies random edits to generated notes and checks after each one that the tracker agrees with a full
    /// analysis, and that the range it re-analyzed holds everything that could have changed.
    @Test(arguments: 0..<16)
    func agreesWithAFullAnalysisAfterRandomEdits(seed: UInt64) throws {
        var random = SeededRandom(seed: seed)
        let lines = seed < 2 ? 400 : 60
        let text = NSMutableString(string: NoteFuzz.note(lines: lines, using: &random))
        let tracker = LivePreviewTracker(text)
        try #require(tracker.preview == LivePreview.analyze(text as String))

        var history: [String] = []
        for step in 0..<40 {
            // Several edits can pile up between two updates, as while an accent is being composed.
            var edit = NoteFuzz.edit(text, using: &random, history: &history)
            for _ in 0..<(random.next(upTo: 6) == 0 ? 2 : 0) {
                edit = edit.followed(by: NoteFuzz.edit(text, using: &random, history: &history))
            }
            let updated = tracker.update(text, after: edit)
            let full = LivePreview.analyze(text as String)
            let context = "seed \(seed), step \(step), edits \(history.suffix(3)), text \((text as String).debugDescription)"
            try #require(tracker.preview == full, Comment(rawValue: context))
            #expect(tracker.markdownLinks(touching: [NSRange(location: 0, length: text.length)]) == Self.markdownLinks(in: text as String), Comment(rawValue: context))
            #expect(NSLocationInRange(edit.range.location, updated) || edit.range.location == NSMaxRange(updated), Comment(rawValue: context))
            #expect(NSMaxRange(edit.range) <= NSMaxRange(updated), Comment(rawValue: context))
            expectSlice(tracker.preview(in: updated), of: full, coversExactly: updated, context)
            expectQueriesMatch(tracker, full, length: text.length, using: &random, context)
        }
    }

    /// The same check on every note of a copy of a real vault, which it only reads.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: perfVault.path(percentEncoded: false))))
    func agreesWithAFullAnalysisOnRealNotes() throws {
        var random = SeededRandom(seed: 7)
        var history: [String] = []
        let notes = try VaultScanner.scan(perfVault).allFiles.filter { $0.kind == .note }
        for item in notes {
            let text = NSMutableString(string: try NoteStore.load(item.url).text)
            let tracker = LivePreviewTracker(text)
            for _ in 0..<8 {
                let edit = NoteFuzz.edit(text, using: &random, history: &history)
                tracker.update(text, after: edit)
                try #require(tracker.preview == LivePreview.analyze(text as String), "\(item.path) after \(history.suffix(3))")
            }
        }
    }

    /// The Markdown links and images, whole, from a parse of the whole note.
    static func markdownLinks(in text: String) -> [NSRange] {
        let note = ParsedNote(text, readsMath: true)
        var collector = SpanCollector(text: text, map: note.map, comments: note.comments(), math: note.math, footnotes: [])
        collector.visit(note.document)
        return collector.linkRanges.map { NSRange($0, in: text) }
    }

    /// The restyle only rewrites `range`, so what it applies has to stay inside it and nothing else may reach into it.
    func expectSlice(_ slice: LivePreview, of full: LivePreview, coversExactly range: NSRange, _ context: String) {
        func inside(_ item: NSRange) -> Bool { item.location >= range.location && NSMaxRange(item) <= NSMaxRange(range) }
        func touches(_ item: NSRange) -> Bool { NSIntersectionRange(item, range).length > 0 }
        #expect(slice.styles.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(slice.hidden.allSatisfy { inside($0.range) && ($0.revealRange.map(inside) ?? true) }, Comment(rawValue: context))
        #expect(slice.blocks.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(slice.links.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(slice.embeds.allSatisfy { inside($0.range) && ($0.lines.map(inside) ?? true) }, Comment(rawValue: context))
        #expect(slice.embeds == full.embeds.filter { inside($0.range) }, Comment(rawValue: context))
        #expect(slice.styles == full.styles.filter { inside($0.range) }, Comment(rawValue: context))
        #expect(slice.hidden == full.hidden.filter { inside($0.range) }, Comment(rawValue: context))
        #expect(full.styles.filter { touches($0.range) }.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(full.hidden.filter { touches($0.range) }.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(full.blocks.filter { touches($0.range) }.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(full.links.filter { touches($0.range) }.allSatisfy { inside($0.range) }, Comment(rawValue: context))
        #expect(full.embeds.filter { touches($0.range) }.allSatisfy { inside($0.range) }, Comment(rawValue: context))
    }

    func expectQueriesMatch(_ tracker: LivePreviewTracker, _ full: LivePreview, length: Int, using random: inout SeededRandom, _ context: String) {
        for _ in 0..<6 {
            let location = random.next(upTo: length + 1)
            let backward = random.next(upTo: 2) == 0
            #expect(tracker.snappedCaret(location, movingBackward: backward) == full.snappedCaret(location, movingBackward: backward), Comment(rawValue: context))
            #expect(tracker.isInsideCode(location) == full.isInsideCode(location), Comment(rawValue: context))

            let selection = NSRange(location: location, length: random.next(upTo: min(8, length - location + 1)))
            // Syntax whose state can depend on the selection has to be in the blocks the selection touches.
            let touched = tracker.preview(touching: [selection]).hidden
            let revealed = full.hidden.filter { !$0.isHidden(for: selection) }
            #expect(revealed.allSatisfy(touched.contains), Comment(rawValue: context))

            let visible = NSRange(location: location, length: random.next(upTo: min(200, length - location + 1)))
            let blocks = tracker.blocks(in: visible)
            #expect(full.blocks.filter { NSIntersectionRange($0.range, visible).length > 0 }.allSatisfy(blocks.contains), Comment(rawValue: context))
        }
        #expect(tracker.frontmatter == full.hidden.first.flatMap { full.blocks.first?.kind == .frontmatter ? $0 : nil }, Comment(rawValue: context))
    }

    @Test func reanalyzesOnlyTheBlocksAroundAnEdit() {
        let text = NSMutableString(string: (1...50).map { "Paragraph \($0) with **bold**.\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "Paragraph 25").location
        text.insert("x", at: location + 3)
        let updated = tracker.update(text, after: .init(range: NSRange(location: location + 3, length: 1), changeInLength: 1))
        // Paragraphs 24 to 26.
        #expect(updated == NSRange(location: text.range(of: "Paragraph 24").location, length: text.range(of: "Paragraph 27").location - text.range(of: "Paragraph 24").location))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    @Test func tellsAFormulaFromTheTextAroundIt() {
        let text = "intro a / b\n\n$$\na / b\n$$\n\nand $x / y$ inline" as NSString
        let tracker = LivePreviewTracker(text)
        #expect(!tracker.isInsideMath(text.range(of: "/").location))
        #expect(tracker.isInsideMath(text.range(of: "a / b\n$$").location + 2))
        #expect(tracker.isInsideMath(text.range(of: "x / y").location + 2))
        #expect(!tracker.isInsideMath(text.range(of: "inline").location))
    }

    @Test func aFenceOpenedAtTheTopTurnsTheRestIntoCode() {
        let text = NSMutableString(string: "intro\n\n" + (1...40).map { "- item \($0) with [[Link]]\n" }.joined())
        let tracker = LivePreviewTracker(text)
        text.insert("```\n", at: 0)
        let updated = tracker.update(text, after: .init(range: NSRange(location: 0, length: 4), changeInLength: 4))
        #expect(updated == NSRange(location: 0, length: text.length))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.isInsideCode(text.length - 3))
    }

    /// A fence that nothing closes turns the rest of the note into code. Typing inside it only stretches the block,
    /// until a line closes it.
    @Test func typingInAnOpenCodeBlockOnlyStretchesIt() throws {
        let text = NSMutableString(string: "Intro\n\n```swift\n" + (1...2000).map { "let value\($0) = [[no]] // #no\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let block = text.range(of: "```swift").location
        var location = NSMaxRange(text.range(of: "let value1000 = [[no]] // #no\n"))
        // A line break first, to type on the empty line it leaves.
        for (offset, typed) in ["\n", "l", "e", "t", "\r", "`", "`"].enumerated() {
            text.insert(typed, at: location)
            let updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
            #expect(updated == NSRange(location: block, length: text.length - block), "after \(typed.debugDescription)")
            try #require(tracker.preview == LivePreview.analyze(text as String))
            location += offset == 0 ? 0 : 1
        }
        // The third backtick makes a fence that closes the block.
        text.insert("`", at: location)
        let updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        #expect(updated.location < block)
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(!tracker.isInsideCode(text.length - 3))
    }

    @Test func closingAFrontmatterFarDownFoldsEverythingAboveIt() {
        let text = NSMutableString(string: "---\ntitle: x\n\n" + (1...30).map { "Line \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        #expect(tracker.frontmatter == nil)
        let location = text.range(of: "Line 20").location
        text.insert("---\n", at: location)
        tracker.update(text, after: .init(range: NSRange(location: location, length: 4), changeInLength: 4))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.frontmatter?.range == NSRange(location: 0, length: location + 4))
    }

    /// Until its closing fence is typed, the frontmatter runs to the end of the note, but that changes nothing
    /// below while the note has no other `---` line.
    @Test func typingAFrontmatterAtTheTopReanalyzesOnlyTheTop() throws {
        let text = NSMutableString(string: "Intro\n\n" + (1...300).map { "Paragraph \($0) with [[Link]].\n\n***\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        for (offset, character) in "---\ntags: x\n---\n".utf16.enumerated() {
            text.insert(String(utf16CodeUnits: [character], count: 1), at: offset)
            let updated = tracker.update(text, after: .init(range: NSRange(location: offset, length: 1), changeInLength: 1))
            #expect(NSMaxRange(updated) < 100, "after typing \(offset + 1) characters")
            try #require(tracker.preview == LivePreview.analyze(text as String))
        }
        #expect(tracker.frontmatter?.range == NSRange(location: 0, length: 16))
    }

    @Test func aRuleAtTheTopOfTheNoteStaysLocal() {
        let text = NSMutableString(string: "---\n\n# Title\n\nIntro\n\n" + (1...300).map { "Paragraph \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "Title").location
        text.insert("x", at: location)
        let updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        #expect(NSMaxRange(updated) < 100)
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    @Test func openingACommentReachesTheMarkThatClosesIt() {
        let text = NSMutableString(string: (1...300).map { $0 == 200 ? "Closes %% here\n\n" : "Paragraph \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "Paragraph 100").location
        text.insert("%%", at: location)
        let opened = tracker.update(text, after: .init(range: NSRange(location: location, length: 2), changeInLength: 2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(NSMaxRange(opened) > text.range(of: "Closes %%").location)

        // Typing inside the comment re-analyzes it whole, since no region starts inside a comment, and no more.
        let inside = text.range(of: "Paragraph 150").location
        text.insert("x", at: inside)
        let typed = tracker.update(text, after: .init(range: NSRange(location: inside, length: 1), changeInLength: 1))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(typed.location < location && NSMaxRange(typed) > text.range(of: "Closes %%").location)
        #expect(NSMaxRange(typed) < text.range(of: "Paragraph 250").location)

        text.deleteCharacters(in: NSRange(location: location, length: 2))
        tracker.update(text, after: .init(range: NSRange(location: location, length: 0), changeInLength: -2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(!tracker.preview.styles.contains { $0.role == .comment })
    }

    @Test func openingAFrontmatterReachesTheFenceThatClosesIt() {
        let paragraphs = (1...30).map { "Paragraph \($0)\n\n" }.joined()
        let text = NSMutableString(string: "Intro\n\n" + paragraphs + "---\n\n" + paragraphs)
        let tracker = LivePreviewTracker(text)
        text.insert("---\n", at: 0)
        let updated = tracker.update(text, after: .init(range: NSRange(location: 0, length: 4), changeInLength: 4))
        let fenceEnd = NSMaxRange(text.range(of: "\n---\n"))
        #expect(tracker.frontmatter?.range == NSRange(location: 0, length: fenceEnd))
        #expect(NSMaxRange(updated) < text.length)
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    @Test(arguments: ["\n", "\r", "pasted\nlines\n"])
    func aLineBreakTypedBeforeDashesClosesTheFrontmatter(typed: String) {
        let text = NSMutableString(string: "---\ntitle: x\n\n" + (1...10).map { "Line \($0)\n\n" }.joined() + "abc---\n\nmore [[Link]]\n")
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "abc---").location + 3
        text.insert(typed, at: location)
        let length = (typed as NSString).length
        tracker.update(text, after: .init(range: NSRange(location: location, length: length), changeInLength: length))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.frontmatter != nil)
    }

    @Test func aLinkReferenceDefinitionReachesLinksAnywhere() {
        let text = NSMutableString(string: "[site] here\n\n" + (1...20).map { "Line \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        #expect(tracker.preview.links.isEmpty)
        text.append("[site]: https://example.com\n")
        tracker.update(text, after: .init(range: NSRange(location: text.length - 28, length: 28), changeInLength: 28))
        // The link, then the address in the definition, which is a bare URL.
        #expect(tracker.preview.links.map(\.target) == [.markdown("https://example.com"), .markdown("https://example.com")])
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    @Test func keepsAWikilinkThatRunsAcrossACarriageReturnTogether() {
        let text = NSMutableString(string: "a [[two\rlines]] b\r\r# Heading\r")
        let tracker = LivePreviewTracker(text)
        #expect(tracker.preview == LivePreview.analyze(text as String))
        text.insert("x", at: text.length - 2)
        tracker.update(text, after: .init(range: NSRange(location: text.length - 3, length: 1), changeInLength: 1))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// A wikilink across CR or CRLF line breaks, blank lines included, can open or close beyond the blocks around
    /// the edit.
    @Test(arguments: [
        ("intro\r\rp1 x\r\rp2\r\rp3 y]]\r\rp4\r\rp5\r", "x", "[["),
        ("intro\r\rp1 [[x\r\rp2\r\rp3\r\rp4 y\r\rp5\r", "y", "]]"),
        ("intro\r\n\r\np1 x\r\n\r\np2\r\n\r\np3 y]]\r\n\r\np4\r\n", "x", "[["),
        ("intro\r\n\r\np1 [[x\r\n\r\np2\r\n\r\np3\r\n\r\np4 y\r\n", "y", "]]"),
    ])
    func aWikilinkAcrossCarriageReturnsReachesPastTheWindow(note: String, near: String, typed: String) {
        let text = NSMutableString(string: note)
        let tracker = LivePreviewTracker(text)
        let found = text.range(of: near)
        let location = typed == "[[" ? found.location : NSMaxRange(found)
        text.insert(typed, at: location)
        tracker.update(text, after: .init(range: NSRange(location: location, length: 2), changeInLength: 2))
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.links.count == 1)
    }

    @Test func spotsWhatMayDefineALinkReference() {
        func labels(_ text: String) -> [String] {
            LivePreviewTracker.definitionLabels(in: text as NSString, range: NSRange(location: 0, length: (text as NSString).length))
        }
        #expect(labels("[site]: https://example.com") == ["site"])
        #expect(labels("> - [ ] [Site]: /url") == ["site"])
        #expect(labels("[a\\]b]: /url") == [LivePreviewTracker.labelKey("a\\]b")])
        #expect(labels("[two\nlines]: /url") == ["twolines"])
        #expect(labels("[ref]: <a b> 'title'") == ["ref"])
        // The parse keeps footnote definitions paragraphs, whatever comes after them.
        #expect(labels("[^1]: https://example.com").isEmpty)
        #expect(labels("- [ ] [^1]: https://example.com").isEmpty)
        #expect(labels("[^two words]: https://example.com") == [LivePreviewTracker.labelKey("^two words")])
        // CommonMark reads these as paragraphs.
        #expect(labels("[^1]: A footnote with a few words.").isEmpty)
        #expect(labels("[ref]: /url and more").isEmpty)
        #expect(labels("[ref]:\n\n/url").isEmpty)
        #expect(labels("[ref]: <unclosed").isEmpty)
        #expect(labels("- [[PUB-768]]: the flag is on").isEmpty)
        #expect(labels("see [site]: there").isEmpty)
        #expect(labels("\\[site]: /url").isEmpty)
        #expect(labels("no colon [here]").isEmpty)
    }

    /// cmark ends a fence that its list item closes on the next line, but a definition there still counts.
    @Test func aDefinitionRightAfterAFenceThatItsListItemCloses() {
        let text = NSMutableString(string: "See [ref].\n\n" + (1...50).map { "Paragraph \($0)\n\n" }.joined() + "- ```\n")
        let tracker = LivePreviewTracker(text)
        let location = text.length
        text.append("[ref]: /url\n")
        tracker.update(text, after: .init(range: NSRange(location: location, length: 12), changeInLength: 12))
        #expect(tracker.preview.links.map(\.target) == [.markdown("/url")])
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// cmark places the inline code of a paragraph that opens with a definition as if the definition were still
    /// there, which mustn't hide the definition.
    @Test func aDefinitionAboveInlineCodeStillCounts() {
        let text = NSMutableString(string: "[label]: https://example.com\n`code\nspan`\n\n" + (1...50).map { "Paragraph \($0)\n\n" }.joined() + "See [LABEL] here.\n")
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "here").location
        text.insert("x", at: location)
        tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// Whatever cmark takes for a definition has to count as one, or a link that uses it would be missed.
    @Test(arguments: [
        "[ref]: /url", "[ref]: /url \"title\"", "[ref]: /url 'title'", "[ref]:\t/url\t(title)", "[ref]:/url", "[ref]: <>",
        "[ref]: <a b>", "[ref]:\n  /next/line", "[ref]: /url\n\"title\"", "[ref]: /url \"open title", "[ref]: /url)x",
        "[ref]: /url and more", "[ref]:\n\n/url", "[ref]: <unclosed", "> [ref]: /url", "- [ref]: /url", "[REF]: /url",
        "[ref]: /url\u{0B}", "[ref]: ü/ñ", "   [ref]: /url", "[ref]: /url\r\"title\"",
    ])
    func countsEveryDefinitionCommonMarkSees(definition: String) {
        let isDefinition = !LivePreview.analyze("[ref]\n\n\(definition)\n").links.isEmpty
        let labels = LivePreviewTracker.definitionLabels(in: definition as NSString, range: NSRange(location: 0, length: (definition as NSString).length))
        #expect(!isDefinition || labels == ["ref"])
    }

    /// CommonMark matches labels after case folding, so a link may use a definition spelled differently.
    @Test(arguments: [("Straße", "STRASSE"), ("ẞ", "ss"), ("ﬁ", "FI"), ("\u{212A}", "k"), ("ΣΑΣ", "σας"), ("İ", "i\u{307}"), ("Foo  Bar", "foo bar"), ("ſ", "S"), ("µ", "μ")])
    func labelsThatCommonMarkMatchesShareAKey(defined: String, used: String) {
        #expect(!LivePreview.analyze("[\(used)]\n\n[\(defined)]: /url\n").links.isEmpty)
        #expect(LivePreviewTracker.labelKey(defined) == LivePreviewTracker.labelKey(used))
    }

    /// A footnote of a few words, or code that looks like a definition, defines nothing, so typing elsewhere stays local.
    @Test(arguments: ["\n[^1]: A footnote with a few words.\n", "\n```ts\ninterface Bag {\n  [key: string]: unknown;\n}\n```\n"])
    func lookalikesOfADefinitionStayLocal(tail: String) {
        let text = NSMutableString(string: (1...300).map { "Paragraph \($0) with [[Link]].\n\n" }.joined() + tail)
        let tracker = LivePreviewTracker(text)
        let location = text.range(of: "Paragraph 150").location
        text.insert("x", at: location)
        let updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        #expect(updated.length < 200)
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// Only the links that may use a definition from outside the re-analyzed blocks need the whole note.
    @Test func aDefinitionFarAwayOnlyReachesTheLinksThatUseIt() {
        let text = NSMutableString(string: "See [site] and [^1].\n\n" + (1...300).map { "Paragraph \($0)\n\n" }.joined() + "[site]: https://example.com\n[^1]: https://example.org\n")
        let tracker = LivePreviewTracker(text)
        func type(_ typed: String, at location: Int) -> NSRange {
            text.insert(typed, at: location)
            let length = (typed as NSString).length
            return tracker.update(text, after: .init(range: NSRange(location: location, length: length), changeInLength: length))
        }

        #expect(type("x", at: text.range(of: "Paragraph 150").location).length < 200)
        #expect(tracker.preview == LivePreview.analyze(text as String))

        type("x", at: text.range(of: "See").location)
        #expect(tracker.preview == LivePreview.analyze(text as String))
        // The paragraph's footnote reference and link, the footnote definition's label, then the bare URLs in the
        // two definitions.
        #expect(tracker.preview.links.map(\.target) == [
            .footnote(FootnoteLink(.definition, label: "1")), .markdown("https://example.com"), .footnote(FootnoteLink(.reference, label: "1")),
            .markdown("https://example.com"), .markdown("https://example.org"),
        ])

        type("/docs", at: NSMaxRange(text.range(of: "https://example.com")))
        #expect(tracker.preview.links[1].target == .markdown("https://example.com/docs"))
        #expect(tracker.preview == LivePreview.analyze(text as String))
    }

    /// A footnote's definition makes the references to it links, however far away they are, and deleting it turns
    /// them back into text. Typing in its text keeps the label defined, so that edit stays local.
    @Test func definingAFootnoteReachesItsReferences() {
        let text = NSMutableString(string: "See [^x].\n\n" + (1...300).map { "Paragraph \($0)\n\n" }.joined())
        let tracker = LivePreviewTracker(text)
        #expect(tracker.preview.links.isEmpty)

        let location = text.length
        let definition = "[^x]: Defined.\n"
        let length = (definition as NSString).length
        text.append(definition)
        var updated = tracker.update(text, after: .init(range: NSRange(location: location, length: length), changeInLength: length))
        #expect(updated.location == 0)
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.links.map(\.target) == [.footnote(FootnoteLink(.definition, label: "x")), .footnote(FootnoteLink(.reference, label: "x"))])

        let inside = text.range(of: "Defined").location
        text.insert("y", at: inside)
        updated = tracker.update(text, after: .init(range: NSRange(location: inside, length: 1), changeInLength: 1))
        #expect(updated.length < 200)
        #expect(tracker.preview == LivePreview.analyze(text as String))

        text.deleteCharacters(in: NSRange(location: location, length: length + 1))
        updated = tracker.update(text, after: .init(range: NSRange(location: location, length: 0), changeInLength: -(length + 1)))
        #expect(updated.location == 0)
        #expect(tracker.preview == LivePreview.analyze(text as String))
        #expect(tracker.preview.links.isEmpty)
    }

    /// Opening a note analyzes all of it on the main thread.
    @Test func analyzesALongNoteQuickly() {
        let text = (1...3000).map { "Paragraph \($0) with some **bold** text.\n\n" }.joined() + "See [^1].\n\n[^1]: A footnote.\n"
        var tracker: LivePreviewTracker?
        let time = ContinuousClock().measure { tracker = LivePreviewTracker(text as NSString) }
        #expect(tracker?.preview.links.count == 2)
        // Looking for footnote labels in the whole note once per region took almost 5 seconds in a debug build.
        #expect(time < .seconds(2))
    }

    @Test func mergesEditsAndMapsRanges() {
        // "abcdef": replace "cd" with "XYZ", then insert "!" at 0.
        let first = LivePreviewTracker.Edit(range: NSRange(location: 2, length: 3), changeInLength: 1)
        let second = LivePreviewTracker.Edit(range: NSRange(location: 0, length: 1), changeInLength: 1)
        #expect(first.followed(by: second) == .init(range: NSRange(location: 0, length: 6), changeInLength: 2))
        #expect(first.map(NSRange(location: 0, length: 1)) == NSRange(location: 0, length: 1))
        #expect(first.map(NSRange(location: 5, length: 1)) == NSRange(location: 6, length: 1))
        #expect(first.map(NSRange(location: 3, length: 0)) == NSRange(location: 2, length: 3))
        // Typing at the caret moves it past the new text.
        let typed = LivePreviewTracker.Edit(range: NSRange(location: 4, length: 1), changeInLength: 1)
        #expect(typed.map(NSRange(location: 4, length: 0)) == NSRange(location: 5, length: 0))
    }
}

/// A small, seeded generator, so a failing run can be replayed.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        // SplitMix64.
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(upTo bound: Int) -> Int {
        bound <= 1 ? 0 : Int(next() % UInt64(bound))
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[next(upTo: items.count)]
    }
}

/// Notes and edits built from pieces of every block and inline syntax the analysis knows, plus the ones
/// that reach across blocks: fences, frontmatter, HTML, setext underlines, tables and reference definitions.
enum NoteFuzz {
    static let pieces = [
        "# Heading with [[Link]]\n", "## Sub **bold** heading\n", "Paragraph with *it*, `code`, [[A|alias]] and #tag.\n",
        "A second line with ~~gone~~ and [site](https://example.com).\n", "\n", "\n", "\n",
        "- item\n", "- [ ] task [[Task]]\n", "- [x] done\n", "\t- nested\n", "  - spaced item\n", "* star\n", "1. one\n", "2) two\n",
        "> quote\n", "> [!tip] Callout\n", "> body with [[X]]\n", "> - quoted item\n", "> [!todo]- Folded\n", "> > [!info]+ Nested\n",
        "> > nested body\n", "> > > deeper\n",
        "```swift\n", "let code = [[no]] // #no\n", "```\n", "~~~\n", "    indented code\n",
        "| a | b |\n", "| --- | --- |\n", "| 1 | [[c\\|d]] |\n",
        "---\n", "***\n", "Setext title\n", "===\n", "<div>\n", "</div>\n", "<!-- comment\n", "-->\n",
        "![[Embed.png]]\n", "  ![[Shot.png|300]]\n", "text ![[icon.png|20]] mid\n", "> ![[quoted.png]]\n",
        "![alt|200](Anexos/x.png)\n", "- ![md](a.png) b\n", "#tag at the start\n", "[[Folder/Note#Heading|shown]] alone\n", "See [[Note#Plan#Week 1]] and [[#^id]]\n", "<https://auto.link>\n",
        "Ação e 😀 [[Ünïcode]]\n", "crlf line\r\n", "cr line\r", "[label] and [x][label]\n",
        "- ```\n", "  code in an item\n", "> ```\n", "> quoted code\n", "<script>\n", "</script>\n", "<pre>\n", "</pre>\n",
        "Lazy *start\n", "end* here\n", "`span\n", "end`\n", "-\n", "+ plus\n", "10. ten\n", "# closed #\n", "#\n",
        "line\u{2028}separator\n", "e\u{301} combining\n", "text---\n", "abc```\n",
        "See [^1], [LABEL] and [multi line].\n", "[^2]: A footnote of a few words.\n", "  [key: string]: unknown;\n",
        "a [[link across\r", "lone CRs]] b\r", "a [[link across a blank CRLF line\r\n\r\n",
        "PR (https://github.com/o/r/pull/1)); e www.x.com.\n", "`https://in.code` and [a](https://x.com/a_(b))\n",
        "%%\n", "%% block opened [[here]]\n", "closed here %% after\n", "a %%inline [[c]] #c%% b\n", "> %% quoted\n",
        "- %% item comment %%\n", "`%%` in code\n", "Paragraph with an id ^para-1\n", "^lone-id\n", "- item ^item\n",
        "|https://x.com/a|b|\n", "_https://u.com_ then https://c.com/a%%c%% and https://k.com`k`\n", "[a %%b%% c](https://l.com)\n",
        "Inline $x_1 *y*$ and $$z^2$$ here\n", "$$\n", "\\frac{a}{b} = [[no]] #no *no*\n", "Costs $5 and $10 or R$ 3\n",
        "> $$ quoted\n", "- $a_1$ item and `$code$`\n", "a $x\n", "y$ across\n", "\\$5 $$E = mc^2$$\n", "$$ x $$\n",
        "piso **$100K** ou R$ 5\n", "https://g.com/u?$select=a&$top=1\n", "==a $b== c$\n", "    $$\n", "- > $$\n", "  > x\n",
        "Mark ==hi== and ==🟢go==.\n", "==open across\n", "lines== close\n",
        "Ref[^n] and ^[inline] here.\n", "[^n]: https://x.com\n", "  continued footnote\n", "> [^q]: quoted definition\n",
    ]
    /// Kept apart, since an edit near one, or near a link that may use one, analyzes the whole note.
    static let definitions = [
        "[label]: https://example.com\n", "[^1]: note\n", "[ref]: /url \"title\"\n", "[Label]: <https://example.org>\n",
        "[multi\nline]:\n/m\n",
    ]
    static let characters = ["x", " ", "\n", "#", "-", ">", "`", "*", "[", "]", "|", "!", "\t", "\r", ":", "~", "=", "<", "é", "😀", "%", "$", "\\"]

    static func note(lines: Int, using random: inout SeededRandom) -> String {
        // A frontmatter, one that nothing closes yet, or none.
        var text = random.pick(["---\ntitle: Fuzz\ntags: [a, b]\n---\n", "---\ntitle: Open\n\n", "", "", ""])
        let pool = random.next(upTo: 4) == 0 ? pieces + definitions : pieces
        for _ in 0..<lines {
            text += random.pick(pool)
        }
        return text
    }

    /// A piece to paste, now and then a reference definition.
    static func piece(using random: inout SeededRandom) -> String {
        random.next(upTo: 40) == 0 ? random.pick(definitions) : random.pick(pieces)
    }

    /// Makes one random edit to `text` and returns it.
    static func edit(_ text: NSMutableString, using random: inout SeededRandom, history: inout [String]) -> LivePreviewTracker.Edit {
        let replaced: NSRange
        let replacement: String
        switch random.next(upTo: 11) {
        case 0, 1, 2:
            replaced = NSRange(location: boundary(in: text, near: random.next(upTo: text.length + 1)), length: 0)
            replacement = random.pick(characters)
        case 3:
            let start = boundary(in: text, near: random.next(upTo: text.length + 1))
            let end = boundary(in: text, near: min(text.length, start + 1 + random.next(upTo: random.next(upTo: 4) == 0 ? 300 : 12)))
            replaced = NSRange(location: start, length: max(end - start, 0))
            replacement = ""
        case 4, 5:
            replaced = NSRange(location: boundary(in: text, near: random.next(upTo: text.length + 1)), length: 0)
            replacement = (0..<(1 + random.next(upTo: 4))).map { _ in piece(using: &random) }.joined()
        case 6:
            let start = boundary(in: text, near: random.next(upTo: text.length + 1))
            let end = boundary(in: text, near: min(text.length, start + random.next(upTo: 40)))
            replaced = NSRange(location: start, length: max(end - start, 0))
            replacement = (0..<(1 + random.next(upTo: 3))).map { _ in piece(using: &random) }.joined()
        case 7:
            // Opens or closes a fence at the start of a line.
            replaced = NSRange(location: lineStart(in: text, near: random.next(upTo: text.length + 1)), length: 0)
            replacement = random.pick(["```\n", "~~~\n", "```js\n"])
        case 8:
            // Toggles the frontmatter: opens or closes it at the top, or drops a fence line.
            if text.hasPrefix("---\n"), random.next(upTo: 2) == 0 {
                replaced = NSRange(location: 0, length: 4)
                replacement = ""
            } else if random.next(upTo: 2) == 0 {
                replaced = NSRange(location: 0, length: 0)
                replacement = "---\n"
            } else {
                replaced = NSRange(location: lineStart(in: text, near: random.next(upTo: text.length + 1)), length: 0)
                replacement = "---\n"
            }
        case 9:
            // Breaks a line right before a `---` or a fence that ends it, which leaves that on a line of its own.
            let found = text.range(of: random.pick(["t---", "c```"]), options: .literal)
            let location = found.location == NSNotFound ? boundary(in: text, near: random.next(upTo: text.length + 1)) : found.location + 1
            replaced = NSRange(location: location, length: 0)
            replacement = random.pick(["\n", "\r", "pasted\n"])
        default:
            // Deletes a whole line, fence lines and blank lines included.
            let line = text.lineRange(for: NSRange(location: min(random.next(upTo: text.length + 1), text.length), length: 0))
            replaced = line
            replacement = ""
        }
        text.replaceCharacters(in: replaced, with: replacement)
        history.append("\(replaced.location),\(replaced.length)→\(replacement.debugDescription)")
        let length = (replacement as NSString).length
        return .init(range: NSRange(location: replaced.location, length: length), changeInLength: length - replaced.length)
    }

    /// The nearest place an edit in a text view can happen: not inside a surrogate pair or a CRLF.
    static func boundary(in text: NSString, near location: Int) -> Int {
        guard location < text.length else { return text.length }
        return text.rangeOfComposedCharacterSequence(at: location).location
    }

    static func lineStart(in text: NSString, near location: Int) -> Int {
        text.lineRange(for: NSRange(location: min(location, text.length), length: 0)).location
    }
}
