import Foundation
import Testing
@testable import VaultKit

/// Paste of a web address over selected text. Each case marks the selection with `⟦` and `⟧`.
@Suite struct LinkPasteTests {
    func link(_ pasted: String, over marked: String) -> String? {
        let (text, selection) = MarkdownFormattingTests.unmark(marked)
        return LinkPaste.link(pasting: pasted, in: text, selection: selection)
    }

    /// The link's destination, as the editor reads it back once the link replaces the selection.
    func target(of link: String) -> String? {
        for link in LivePreview.analyze(link).links {
            if case .markdown(let destination) = link.target {
                return destination
            }
        }
        return nil
    }

    @Test func webAddressesAreOneAddressAndNothingElse() {
        #expect(LinkPaste.webAddress(in: "https://obsidian.md") == "https://obsidian.md")
        #expect(LinkPaste.webAddress(in: "  http://example.com/a?b=1#c\n") == "http://example.com/a?b=1#c")
        #expect(LinkPaste.webAddress(in: "HTTPS://Example.com") == "HTTPS://Example.com")
        #expect(LinkPaste.webAddress(in: "mailto:me@example.com") == "mailto:me@example.com")
        #expect(LinkPaste.webAddress(in: "https://example.com/my file.pdf") == "https://example.com/my file.pdf")
        #expect(LinkPaste.webAddress(in: "example.com") == nil)
        #expect(LinkPaste.webAddress(in: "ftp://example.com") == nil)
        #expect(LinkPaste.webAddress(in: "https://") == nil)
        #expect(LinkPaste.webAddress(in: "https://example.com and more") == nil)
        #expect(LinkPaste.webAddress(in: "https://a.com\nhttps://b.com") == nil)
        #expect(LinkPaste.webAddress(in: "see https://example.com") == nil)
    }

    @Test func aWebAddressOverSelectedTextMakesALink() {
        #expect(link("https://obsidian.md", over: "Try ⟦Obsidian⟧ today") == "[Obsidian](https://obsidian.md)")
        #expect(link(" https://obsidian.md\n", over: "⟦Obsidian⟧") == "[Obsidian](https://obsidian.md)")
        #expect(link("mailto:me@example.com", over: "⟦write me⟧") == "[write me](mailto:me@example.com)")
        #expect(link("https://example.com", over: "- [ ] ⟦task⟧") == "[task](https://example.com)")
        #expect(link("https://example.com", over: "**⟦bold⟧**") == "[bold](https://example.com)")
    }

    @Test func pasteGoesOnAsUsualWhenItIsntOneAddressOverText() {
        #expect(link("https://example.com", over: "no |selection") == nil)
        #expect(link("not a link", over: "⟦text⟧") == nil)
        #expect(link("https://example.com", over: "⟦two\nlines⟧") == nil)
    }

    @Test func textThatIsAlreadyALinkOrCodeStaysAsItIs() {
        #expect(link("https://example.com", over: "[⟦old⟧](https://old.com)") == nil)
        #expect(link("https://example.com", over: "⟦[[Note]]⟧") == nil)
        #expect(link("https://example.com", over: "see ⟦https://old.com⟧") == nil)
        #expect(link("https://example.com", over: "`⟦code⟧`") == nil)
        #expect(link("https://example.com", over: "```\n⟦code⟧\n```") == nil)
        #expect(link("https://example.com", over: "![[⟦image.png⟧]]") == nil)
        #expect(link("https://example.com", over: "$⟦x^2⟧$") == nil)
        #expect(link("https://example.com", over: "%%⟦hidden⟧%%") == nil)
        #expect(link("https://example.com", over: "---\ntitle: ⟦x⟧\n---\nbody") == nil)
        let table = "| a | b |\n|---|---|\n| c | ![alt](d.png) |"
        #expect(LinkPaste.link(pasting: "https://example.com", in: table, selection: (table as NSString).range(of: "alt")) == nil)
        // Text right next to a link isn't in it.
        #expect(link("https://example.com", over: "[a](b) ⟦c⟧") == "[c](https://example.com)")
    }

    func isInside(_ marked: String) -> Bool {
        let (text, selection) = MarkdownFormattingTests.unmark(marked)
        return LinkPaste.isInsideLinkOrCode(selection, in: text)
    }

    @Test func pastesLandInsideLinksEmbedsAndCode() {
        #expect(isInside("[⟦Obsidian⟧](https://obsidian.md)"))
        #expect(isInside("[Obs|idian](https://obsidian.md)"))
        #expect(isInside("[Obsidian](https://obs|idian.md)"))
        #expect(isInside("[[No|te]]"))
        #expect(isInside("![[image.png|]]"))
        #expect(isInside("![alt](im|age.png)"))
        #expect(isInside("see https://exa|mple.com"))
        #expect(isInside("`co|de`"))
        #expect(isInside("```\nco|de\n```"))
        // In a table. Its pipes can't be marked here, since `|` marks the caret.
        let table = "| a | b |\n|---|---|\n| [label](https://b.com) | ![alt](d.png) |"
        #expect(LinkPaste.isInsideLinkOrCode((table as NSString).range(of: "label"), in: table))
        #expect(LinkPaste.isInsideLinkOrCode((table as NSString).range(of: "alt"), in: table))
        // A selection with one end in a link.
        #expect(isInside("⟦Try [Obs⟧idian](https://obsidian.md)"))
        #expect(isInside("[Obs⟦idian](https://obsidian.md) today⟧"))
        // At the end of a code block nobody has closed yet, as right after typing its fence.
        #expect(isInside("Intro\n\n```swift\n|"))
        #expect(isInside("Intro\n\n```|"))
        // No fence comes before or after an indented code block's code, so a caret right before or after the code is in it.
        #expect(isInside("    |code"))
        #expect(isInside("    code|"))
        #expect(isInside("\t|code"))
        #expect(isInside("Intro\n\n    |code\n    more\n\nafter"))
        #expect(isInside("Intro\n\n    code\n    more|\n\nafter"))
        #expect(isInside("- item\n\n      |code"))
        #expect(isInside("    ⟦code⟧"))
        // A wikilink or a web address in the properties.
        #expect(isInside("---\nrelated: \"[[No|te]]\"\n---\nbody"))
        #expect(isInside("---\nsite: https://exa|mple.com\n---\nbody"))
        // An empty wikilink, embed or code span, as autopair leaves after typing `[[` or a backtick.
        #expect(isInside("A [[|]] B"))
        #expect(isInside("G ![[|]] H"))
        #expect(isInside("C `|` D"))
        #expect(isInside("C `|`"))
    }

    @Test func pastesOverAWholeLinkOrNextToOneArentInsideIt() {
        #expect(!isInside("⟦[Obsidian](https://obsidian.md)⟧"))
        #expect(!isInside("Try ⟦[Obsidian](https://obsidian.md) today⟧"))
        #expect(!isInside("|[Obsidian](https://obsidian.md)"))
        #expect(!isInside("[Obsidian](https://obsidian.md)|"))
        #expect(!isInside("[[Note]] |"))
        #expect(!isInside("`code` ⟦text⟧"))
        #expect(!isInside("```\ncode\n```\n|"))
        #expect(!isInside("|```\ncode\n```"))
        #expect(!isInside("|`code`"))
        #expect(!isInside("`code`|"))
        #expect(!isInside("[[a]]|[[b]]"))
        // Before an indented code block's indentation ends, or on the blank line after it.
        #expect(!isInside("|    code"))
        #expect(!isInside("  |  code"))
        #expect(!isInside("Intro\n\n    code\n    more\n|\nafter"))
        #expect(!isInside("⟦    code⟧"))
        #expect(!isInside("**⟦bold⟧**"))
        // Formulas and comments take converted HTML, as in Obsidian. The properties aren't a link or code either, though HTML pastes there as plain text (see `takesPlainText`).
        #expect(!isInside("$⟦x^2⟧$"))
        #expect(!isInside("%%⟦hidden⟧%%"))
        #expect(!isInside("---\ntitle: ⟦x⟧\n---\nbody"))
    }

    /// The editor passes its own analysis, kept up to date as you type, and it has to give the same answers as a fresh one.
    @Test func theEditorsAnalysisGivesTheSameAnswers() {
        let text = NSMutableString(string: """
            ---
            title: Note
            ---
            See [the ref][r], [[Note]], ![[image.png]], https://example.com, `code`, $x^2$ and %%hidden%%.

            | a | b |
            |---|---|
            | [label](https://b.com) | ![alt](d.png) |

                indented code

            ```swift
            let fenced = 1
            ```

            [r]: https://ref.com

            ```
            open
            """)
        let tracker = LivePreviewTracker(text)
        for word in ["Note]]", "label", "indented", "fenced"] {
            let location = text.range(of: word).location
            text.insert("x", at: location)
            tracker.update(text, after: .init(range: NSRange(location: location, length: 1), changeInLength: 1))
        }
        let note = text as String
        for word in ["ref]", "alt", "xNote", "xindented"] {
            #expect(LinkPaste.isInsideLinkOrCode(NSRange(location: text.range(of: word).location + 1, length: 0), in: note, analysis: tracker), "\(word)")
        }
        for location in 0...text.length {
            for length in [0, 3] where location + length <= text.length {
                let selection = NSRange(location: location, length: length)
                let context = Comment(rawValue: MarkdownFormattingTests.mark(note, selection))
                #expect(LinkPaste.isInsideLinkOrCode(selection, in: note, analysis: tracker) == LinkPaste.isInsideLinkOrCode(selection, in: note), context)
                #expect(LinkPaste.takesPlainText(selection, in: note, analysis: tracker) == LinkPaste.takesPlainText(selection, in: note), context)
                #expect(LinkPaste.link(pasting: "https://x.com", in: note, selection: selection, analysis: tracker) == LinkPaste.link(pasting: "https://x.com", in: note, selection: selection), context)
            }
        }
    }

    @Test func addressesWithBlankSpaceGoBetweenAngleBrackets() {
        let made = link("https://example.com/my file.pdf", over: "⟦the file⟧")
        #expect(made == "[the file](<https://example.com/my file.pdf>)")
        #expect(made.flatMap(target) == "https://example.com/my file.pdf")
    }

    @Test func parenthesesThatDontPairUpAreEscaped() {
        let paired = link("https://en.wikipedia.org/wiki/Swift_(programming_language)", over: "⟦Swift⟧")
        #expect(paired == "[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language))")
        #expect(paired.flatMap(target) == "https://en.wikipedia.org/wiki/Swift_(programming_language)")
        let unpaired = link("https://example.com/a)b", over: "⟦odd⟧")
        #expect(unpaired == "[odd](https://example.com/a\\)b)")
        #expect(unpaired.flatMap(target) == "https://example.com/a)b")
    }

    @Test func bracketsInTheTextThatDontPairUpAreEscaped() {
        #expect(link("https://example.com", over: "⟦a [b] c⟧") == "[a [b] c](https://example.com)")
        let unpaired = link("https://example.com", over: "⟦a ] b⟧")
        #expect(unpaired == "[a \\] b](https://example.com)")
        #expect(unpaired.flatMap(target) == "https://example.com")
        let backslash = link("https://example.com", over: "⟦dir\\⟧")
        #expect(backslash == "[dir\\\\](https://example.com)")
        #expect(backslash.flatMap(target) == "https://example.com")
    }
}
