import Foundation
import Testing
@testable import VaultKit

/// The Format menu's commands. Each case marks the selection with `⟦` and `⟧`, or the caret with `|`, in the text
/// before and after.
@Suite struct MarkdownFormattingTests {
    /// Reads `[selection]` or `|` out of `marked`.
    static func unmark(_ marked: String) -> (text: String, selection: NSRange) {
        let ns = marked as NSString
        let caret = ns.range(of: "|")
        if caret.location != NSNotFound {
            return (ns.replacingCharacters(in: caret, with: ""), NSRange(location: caret.location, length: 0))
        }
        let open = ns.range(of: "⟦")
        let close = ns.range(of: "⟧")
        let text = ns.replacingCharacters(in: close, with: "").replacingOccurrences(of: "⟦", with: "")
        return (text, NSRange(location: open.location, length: close.location - open.location - 1))
    }

    static func mark(_ text: String, _ selection: NSRange) -> String {
        let ns = text as NSString
        if selection.length == 0 {
            return ns.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "|")
        }
        return ns.substring(to: selection.location) + "⟦" + ns.substring(with: selection) + "⟧" + ns.substring(from: NSMaxRange(selection))
    }

    func run(_ marked: String, _ command: (String, NSRange) -> TextChange?) -> String? {
        let (text, selection) = Self.unmark(marked)
        guard let change = command(text, selection) else { return nil }
        return Self.mark(TextEdit.applying(change.edits, to: text), change.selection)
    }

    func toggle(_ style: MarkdownFormatting.InlineStyle, _ marked: String) -> String? {
        run(marked) { MarkdownFormatting.toggle(style, in: $0, selection: $1) }
    }

    func line(_ style: MarkdownFormatting.LineStyle, _ marked: String) -> String? {
        run(marked) { MarkdownFormatting.toggle(style, in: $0, selection: $1) }
    }

    // MARK: Inline

    @Test func wrapsTheSelectionAndKeepsItSelected() {
        #expect(toggle(.bold, "um ⟦dois⟧ três") == "um **⟦dois⟧** três")
        #expect(toggle(.italic, "um ⟦dois⟧ três") == "um *⟦dois⟧* três")
        #expect(toggle(.strikethrough, "⟦dois⟧") == "~~⟦dois⟧~~")
        #expect(toggle(.highlight, "⟦dois⟧") == "==⟦dois⟧==")
        #expect(toggle(.code, "⟦dois⟧") == "`⟦dois⟧`")
    }

    @Test func unwrapsWhatIsAlreadyStyled() {
        #expect(toggle(.bold, "um **⟦dois⟧** três") == "um ⟦dois⟧ três")
        #expect(toggle(.bold, "um ⟦**dois**⟧ três") == "um ⟦dois⟧ três")
        #expect(toggle(.italic, "_⟦dois⟧_") == "⟦dois⟧")
        #expect(toggle(.strikethrough, "~~⟦dois⟧~~") == "⟦dois⟧")
        #expect(toggle(.code, "`⟦dois⟧`") == "⟦dois⟧")
    }

    @Test func boldAndItalicShareTheirStars() {
        #expect(toggle(.italic, "**⟦dois⟧**") == "***⟦dois⟧***")
        #expect(toggle(.bold, "*⟦dois⟧*") == "***⟦dois⟧***")
        #expect(toggle(.italic, "***⟦dois⟧***") == "**⟦dois⟧**")
        #expect(toggle(.bold, "***⟦dois⟧***") == "*⟦dois⟧*")
        // Italic over a bold selection makes it both.
        #expect(toggle(.italic, "⟦**dois**⟧") == "*⟦**dois**⟧*")
    }

    @Test func takesTheWordAtTheCaret() {
        #expect(toggle(.bold, "um do|is três") == "um **do|is** três")
        #expect(toggle(.bold, "um |dois três") == "um **|dois** três")
        #expect(toggle(.bold, "um dois| três") == "um **dois|** três")
        #expect(toggle(.bold, "um **do|is** três") == "um do|is três")
        #expect(toggle(.italic, "ação|") == "*ação|*")
        #expect(toggle(.italic, "_it|alic_") == "it|alic")
    }

    @Test func unwrapsTheSpanAroundTheCaretOrSelection() {
        #expect(toggle(.bold, "Read **two wo|rds** now") == "Read two wo|rds now")
        #expect(toggle(.bold, "**hel|lo world**") == "hel|lo world")
        #expect(toggle(.bold, "**hello ⟦world⟧**") == "hello ⟦world⟧")
        #expect(toggle(.bold, "**a *b|* c**") == "a *b|* c")
        #expect(toggle(.italic, "Read *two wo|rds* now") == "Read two wo|rds now")
        #expect(toggle(.strikethrough, "~~one tw|o~~") == "one tw|o")
        #expect(toggle(.highlight, "A ==very impor|tant== note") == "A very impor|tant note")
        #expect(toggle(.code, "Run `git sta|tus` now") == "Run git sta|tus now")
        // Two lines of one span share its delimiters.
        #expect(toggle(.bold, "**a⟦b\nc⟧d**") == "a⟦b\nc⟧d")
    }

    @Test func unwrapsACodeSpanThatBreaksALineInAListOrQuote() {
        #expect(toggle(.code, "- a `code\nmo⟦re⟧` end") == "- a code\nmo⟦re⟧ end")
        #expect(toggle(.code, "> a `code\n> mo⟦re⟧` end") == "> a code\n> mo⟦re⟧ end")
    }

    @Test func unwrapsAStrikethroughThatBreaksALine() {
        #expect(toggle(.strikethrough, "> q ~~zeta\nlazy ⟦xi⟧~~ end") == "> q zeta\nlazy ⟦xi⟧ end")
        #expect(toggle(.strikethrough, "plain ~~sa\n⟦sb⟧~~ end") == "plain sa\n⟦sb⟧ end")
    }

    /// cmark doesn't break lines at these. The source map that places its spans in the note mustn't either, or the
    /// unwrap would delete the wrong characters.
    @Test(arguments: ["\u{2028}", "\u{2029}", "\u{85}", "\u{0B}", "\u{0C}"])
    func unwrapsOnlyRealDelimitersAfterOddLineBreaks(separator: String) {
        #expect(toggle(.bold, "para\(separator)more\n\n**t|wo words** here") == "para\(separator)more\n\nt|wo words here")
    }

    @Test func leavesDelimitersThatDontPairAlone() {
        #expect(toggle(.italic, "2 * |3 * 4") == "2 * *|3* * 4")
        #expect(toggle(.highlight, "x == |y == z") == "x == ==|y== == z")
        #expect(toggle(.italic, "snake_ca|se_name") == "*snake_ca|se_name*")
    }

    @Test func takesAWholeLinkOrTagAtTheCaret() {
        #expect(toggle(.bold, "see [[No|te]]") == "see **[[No|te]]**")
        #expect(toggle(.bold, "see **[[No|te]]**") == "see [[No|te]]")
        #expect(toggle(.italic, "#ta|g") == "*#ta|g*")
    }

    @Test func takesInTheSpansASelectionReaches() {
        #expect(toggle(.bold, "⟦**a** b⟧") == "**⟦a b⟧**")
        #expect(toggle(.bold, "**hel⟦lo** wo⟧rld") == "**hel⟦lo wo⟧**rld")
    }

    @Test func anEmptyPairToTypeIntoComesAndGoes() {
        #expect(toggle(.bold, "um | três") == "um **|** três")
        #expect(toggle(.bold, "um **|** três") == "um | três")
        #expect(toggle(.code, "|") == "`|`")
    }

    @Test func eachLineGetsItsOwnPairPastItsMarker() {
        #expect(toggle(.bold, "⟦- um\n- dois⟧") == "- **⟦um**\n- **dois⟧**")
        #expect(toggle(.bold, "- **⟦um**\n- **dois⟧**") == "- ⟦um\n- dois⟧")
        #expect(toggle(.bold, "⟦## Título ⟧\n") == "## **⟦Título⟧** \n")
        #expect(toggle(.bold, "⟦um\n\ndois⟧") == "**⟦um**\n\n**dois⟧**")
        #expect(toggle(.bold, "⟦ ⟧") == nil)
    }

    // MARK: Links

    @Test func insertsAMarkdownLink() {
        #expect(run("ver ⟦o site⟧") { MarkdownFormatting.insertLink(in: $0, selection: $1) } == "ver [o site](|)")
        #expect(run("ver ⟦https://obsidian.md⟧") { MarkdownFormatting.insertLink(in: $0, selection: $1) } == "ver [|](https://obsidian.md)")
        #expect(run("ver |") { MarkdownFormatting.insertLink(in: $0, selection: $1) } == "ver [|]()")
    }

    // MARK: Lines

    @Test func setsHeadingsAndBody() {
        #expect(line(.heading(2), "Tí|tulo") == "## Tí|tulo")
        #expect(line(.heading(1), "### Tí|tulo") == "# Tí|tulo")
        #expect(line(.heading(3), "- Tí|tulo") == "### Tí|tulo")
        #expect(line(.heading(2), "## Tí|tulo") == "## Tí|tulo")
        #expect(line(.body, "## Tí|tulo") == "Tí|tulo")
        #expect(line(.body, "\t- [x] Tí|tulo") == "Tí|tulo")
        #expect(line(.heading(2), "> Tí|tulo") == "> ## Tí|tulo")
        #expect(line(.heading(1), "|") == "# |")
    }

    @Test func togglesBulletLists() {
        #expect(line(.bulletList, "⟦um\n\ndois⟧") == "- ⟦um\n\n- dois⟧")
        #expect(line(.bulletList, "⟦- um\n- dois⟧") == "⟦um\ndois⟧")
        #expect(line(.bulletList, "1. u|m") == "- u|m")
        #expect(line(.bulletList, "* [ ] u|m") == "* u|m")
        #expect(line(.bulletList, "|") == "- |")
    }

    @Test func togglesNumberedListsAndCountsOn() {
        #expect(line(.numberedList, "⟦um\ndois⟧") == "1. ⟦um\n2. dois⟧")
        #expect(line(.numberedList, "⟦1. um\n2. dois⟧") == "⟦um\ndois⟧")
        #expect(line(.numberedList, "1. um\ndo|is") == "1. um\n2. do|is")
        #expect(line(.numberedList, "⟦- um\n\t- dois\n- três⟧") == "1. ⟦um\n\t1. dois\n2. três⟧")
    }

    @Test func togglesQuotes() {
        #expect(line(.quote, "⟦um\n\ndois⟧") == "> ⟦um\n>\n> dois⟧")
        #expect(line(.quote, "⟦> um\n>\n> dois⟧") == "⟦um\n\ndois⟧")
        #expect(line(.quote, "> > u|m") == "> u|m")
        #expect(line(.quote, "- u|m") == "> - u|m")
    }

    /// What Obsidian 1.15's Toggle checkbox status gives for the same lines.
    @Test func togglesChecklists() {
        let checklist = { (marked: String) in self.run(marked) { MarkdownFormatting.toggleChecklist(in: $0, selection: $1) } }
        #expect(checklist("u|m") == "- [ ] u|m")
        #expect(checklist("- u|m") == "- [ ] u|m")
        #expect(checklist("1. u|m") == "1. [ ] u|m")
        #expect(checklist("- [ ] u|m") == "- [x] u|m")
        #expect(checklist("- [x] u|m") == "- [ ] u|m")
        #expect(checklist("- [/] u|m") == "- [ ] u|m")
        #expect(checklist("> u|m") == "> - [ ] u|m")
        #expect(checklist("|") == "- [ ] |")
        #expect(checklist("\t- [ ] |a") == "\t- [x] |a")
        #expect(checklist("1) [ ] |a") == "1) [x] |a")
        #expect(checklist("  pl|ain") == "  - [ ] pl|ain")
        #expect(checklist("# |T") == "- [ ] # |T")
    }

    /// Obsidian changes the selected lines together, and a line without a box makes the others lose theirs.
    @Test func togglesSeveralLinesTogether() {
        let checklist = { (marked: String) in self.run(marked) { MarkdownFormatting.toggleChecklist(in: $0, selection: $1) } }
        #expect(checklist("⟦- [ ] a\n- [x] b⟧") == "- [x] ⟦a\n- [x] b⟧")
        #expect(checklist("⟦- [x] a\n- [/] b⟧") == "- [ ] ⟦a\n- [ ] b⟧")
        #expect(checklist("⟦- [ ] a\n- b⟧") == "- ⟦a\n- [ ] b⟧")
        #expect(checklist("⟦- [x] a\n- b\nc⟧") == "- ⟦a\n- [ ] b\n- [ ] c⟧")
        #expect(checklist("⟦um\n\n- [x] dois⟧") == "- [ ] ⟦um\n\n- dois⟧")
        #expect(checklist("⟦\n\n⟧") == nil)
        // A line the selection only reaches the start of is left alone, like in the app's other line commands.
        #expect(checklist("⟦um\n⟧dois") == "- [ ] ⟦um\n⟧dois")
    }

    // MARK: Blocks

    @Test func insertsCallouts() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        #expect(callout("|") == "> [!note] |")
        #expect(callout("⟦um\n\ndois⟧") == "> [!note]\n> ⟦um\n>\n> dois⟧")
        #expect(callout("u|m") == "> [!note]\n> u|m")
    }

    /// A line in a quote or callout gets a callout nested in it, which keeps the outer one whole.
    @Test func nestsACalloutInTheQuoteItsLineIsIn() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        #expect(callout("> [!tip]+ Título\n> te|xto") == "> [!tip]+ Título\n> > [!note]\n> > te|xto")
        #expect(callout("> [!tip] Título\n> ⟦um\n>\n> dois⟧") == "> [!tip] Título\n> > [!note]\n> > ⟦um\n> >\n> > dois⟧")
        #expect(callout("> [!tip] Título\n> |") == "> [!tip] Título\n> > [!note] |")
        #expect(callout("> [!tip] Título\n|> texto") == "> [!tip] Título\n> > [!note]\n> > |texto")
        #expect(callout("> [!tip] Fora\n> > [!note] De|ntro") == "> [!tip] Fora\n> > [!note]\n> > > [!note] De|ntro")
        // A callout's title takes the whole callout inside the new one, and an empty title keeps its type.
        #expect(callout("> [!warning]|\n> corpo") == "> [!note]\n> > [!warning]|\n> > corpo")
        #expect(callout("> [!tip] Tí|tulo\n> um\n> dois\n\nFora") == "> [!note]\n> > [!tip] Tí|tulo\n> > um\n> > dois\n\nFora")
        #expect(callout("> [!tip] Fora\n> > [!note] De|ntro\n> > corpo\n> resto") == "> [!tip] Fora\n> > [!note]\n> > > [!note] De|ntro\n> > > corpo\n> resto")
        // A whole callout, or a quote under a paragraph, goes inside the new callout.
        #expect(callout("⟦> [!tip] Título\n> texto⟧") == "> [!note]\n> ⟦> [!tip] Título\n> > texto⟧")
        #expect(callout("Antes\n> te|xto") == "Antes\n> [!note]\n> > te|xto")
    }

    /// Right under a line quoted deeper, the new callout's first line would carry on that line's quote, so a line
    /// of the outer quote marks goes between them.
    @Test func separatesACalloutFromADeeperQuoteAbove() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        #expect(callout("> [!tip] T\n> > dentro\n> te|xto") == "> [!tip] T\n> > dentro\n>\n> > [!note]\n> > te|xto")
        #expect(callout("> [!tip] T\n> > dentro\n> |") == "> [!tip] T\n> > dentro\n>\n> > [!note] |")
        #expect(callout("> [!tip] T\n> > dentro\n> >\n> te|xto") == "> [!tip] T\n> > dentro\n> >\n>\n> > [!note]\n> > te|xto")
        #expect(callout("> fora\nte|xto") == "> fora\n\n> [!note]\n> te|xto")
    }

    /// A line of the outer quote marks goes after the new callout when the quote or callout it sits in goes on below,
    /// or the next line would carry on the callout's last paragraph.
    @Test func endsACalloutBeforeTheRestOfTheQuote() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        #expect(callout("> [!tip] T\n> a|\n> b") == "> [!tip] T\n> > [!note]\n> > a|\n>\n> b")
        #expect(callout("> um\n> do|is\n> tres") == "> um\n> > [!note]\n> > do|is\n>\n> tres")
        #expect(callout("> [!tip] T\n> ⟦a\n> b⟧\n> c") == "> [!tip] T\n> > [!note]\n> > ⟦a\n> > b⟧\n>\n> c")
        #expect(callout("> [!tip] T\n> |\n> b") == "> [!tip] T\n> > [!note] |\n>\n> b")
        #expect(callout("> [!tip] T\n> a|\n> > b") == "> [!tip] T\n> > [!note]\n> > a|\n>\n> > b")
        #expect(callout("> [!tip] T\r\n> a|\r\n>b") == "> [!tip] T\r\n> > [!note]\r\n> > a|\r\n>\r\n>b")
        // A blank line already ends the callout.
        #expect(callout("> [!tip] T\n> a|\n>\n> b") == "> [!tip] T\n> > [!note]\n> > a|\n>\n> b")

        // The new callout ends at the separator, and the line under it stays in the outer quote or callout.
        let cases = [
            ("> [!tip] T\n> a|\n> b", "> > [!note]\n> > a\n", "b"),
            ("> um\n> do|is\n> tres", "> > [!note]\n> > dois\n", "tres"),
            ("> [!tip] T\n> |\n> b", "> > [!note] \n", "b"),
        ]
        for (marked, inner, rest) in cases {
            let text = (callout(marked) ?? "").replacingOccurrences(of: "|", with: "") as NSString
            let blocks = LivePreview.analyze(text as String).blocks
            let note = blocks.first { $0.kind == .callout(kind: "note") }
            #expect(note.map { text.substring(with: $0.range) } == inner)
            let outer = CalloutType.callout(at: text.range(of: rest, options: .backwards).location, in: blocks, text: text)
            #expect(outer?.kind != .callout(kind: "note"))
        }
    }

    @Test func insertsRulesThatDontMakeHeadings() {
        let rule = { (marked: String) in self.run(marked) { MarkdownFormatting.insertRule(in: $0, selection: $1) } }
        #expect(rule("texto|") == "texto\n\n---\n|")
        #expect(rule("texto\n|") == "texto\n\n---\n|")
        #expect(rule("texto\n\n|\nmais") == "texto\n\n---\n|\nmais")
        #expect(rule("|") == "\n---\n|")
        #expect(rule("te|xto\nmais") == "texto\n\n---\n|\nmais")
    }

    /// In a callout, the rule and the caret's new line keep the quote marks, and a callout's title stays.
    @Test func insertsRulesInsideCallouts() {
        let rule = { (marked: String) in self.run(marked) { MarkdownFormatting.insertRule(in: $0, selection: $1) } }
        #expect(rule("> [!note] T\n> um|\n> dois") == "> [!note] T\n> um\n>\n> ---\n> |\n> dois")
        #expect(rule("> [!note] T\n> um\n> |\n> dois") == "> [!note] T\n> um\n>\n> ---\n> |\n> dois")
        #expect(rule("> [!note] T\n> um\n>\n> |") == "> [!note] T\n> um\n>\n> ---\n> |")
        #expect(rule("> [!warning]|\n> corpo") == "> [!warning]\n>\n> ---\n> |\n> corpo")
        #expect(rule("> [!warning]\n> |\n> corpo") == "> [!warning]\n>\n> ---\n> |\n> corpo")
        #expect(rule("> [!note] T\n> > fundo|") == "> [!note] T\n> > fundo\n> >\n> > ---\n> > |")
        #expect(rule("> fora\n> > [!tip] T\n> > um|") == "> fora\n> > [!tip] T\n> > um\n> >\n> > ---\n> > |")
    }

    /// In a plain quote, the rule goes under the quote.
    @Test func insertsRulesUnderPlainQuotes() {
        let rule = { (marked: String) in self.run(marked) { MarkdownFormatting.insertRule(in: $0, selection: $1) } }
        #expect(rule("> um|") == "> um\n\n---\n|")
        #expect(rule("> um|\n> dois") == "> um\n\n---\n|\n> dois")
        #expect(rule("> um\n> |\n> dois") == "> um\n\n---\n|\n> dois")
        #expect(rule("> um\n>\n> |") == "> um\n>\n---\n|")
        #expect(rule("> > fundo|") == "> > fundo\n\n---\n|")
    }

    /// A note that ends its lines with `\r\n` gets them in a new callout or rule too, even on its last line.
    /// Quote marks copied from a line without a space after its last `>` get one.
    @Test func spacesQuoteMarksCopiedFromABareQuoteLine() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        let rule = { (marked: String) in self.run(marked) { MarkdownFormatting.insertRule(in: $0, selection: $1) } }
        #expect(callout("> [!tip] T\n>|") == "> [!tip] T\n> > [!note] |")
        #expect(callout("> [!tip] T\n>te|xto") == "> [!tip] T\n> > [!note]\n> > te|xto")
        #expect(callout("> [!warning]|\n> um\n>\n> dois") == "> [!note]\n> > [!warning]|\n> > um\n> >\n> > dois")
        #expect(callout("> [!tip] Fora\n> > [!note] De|ntro\n> >\n> > corpo") == "> [!tip] Fora\n> > [!note]\n> > > [!note] De|ntro\n> > >\n> > > corpo")
        #expect(rule("> [!note] T\n>|") == "> [!note] T\n>\n> ---\n> |")
        #expect(rule("> [!note] T\n>um|") == "> [!note] T\n>um\n>\n> ---\n> |")
    }

    @Test func keepsTheNotesLineBreaksInCalloutsAndRules() {
        let callout = { (marked: String) in self.run(marked) { MarkdownFormatting.insertCallout(in: $0, selection: $1) } }
        let rule = { (marked: String) in self.run(marked) { MarkdownFormatting.insertRule(in: $0, selection: $1) } }
        #expect(callout("te|xto\r\nmais") == "> [!note]\r\n> te|xto\r\nmais")
        #expect(callout("a\r\n> [!tip] T\r\n> te|xto") == "a\r\n> [!tip] T\r\n> > [!note]\r\n> > te|xto")
        #expect(callout("> fora\r\nte|xto") == "> fora\r\n\r\n> [!note]\r\n> te|xto")
        #expect(rule("texto|\r\nmais") == "texto\r\n\r\n---\r\n|\r\nmais")
        #expect(rule("a\r\n> [!note] T\r\n> um|") == "a\r\n> [!note] T\r\n> um\r\n>\r\n> ---\r\n> |")
    }

    @Test func deletesLines() {
        let delete = { (marked: String) in self.run(marked) { MarkdownFormatting.deleteLines(in: $0, selection: $1) } }
        #expect(delete("um\ndo|is\ntrês") == "um\n|três")
        #expect(delete("um\ndois\ntr|ês") == "um\ndois|")
        #expect(delete("⟦um\ndo⟧is\ntrês") == "|três")
        #expect(delete("só|") == "|")
        #expect(delete("|") == nil)
        // The break before the last line closes the frontmatter, which the editor won't let go.
        #expect(delete("---\na: 1\n---\nbo|dy") == "---\na: 1\n---\n|")
        #expect(delete("---\na: 1\n---\num\ndo|is") == "---\na: 1\n---\num|")
    }

    @Test func copiesTheCaretsLineWithItsBreak() {
        #expect(MarkdownFormatting.lineRange(at: 4, in: "um\ndois\ntrês") == NSRange(location: 3, length: 5))
        #expect(MarkdownFormatting.lineRange(at: 9, in: "um\ndois\ntrês") == NSRange(location: 8, length: 4))
    }
}
