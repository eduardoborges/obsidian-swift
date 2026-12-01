import Testing
@testable import VaultKit

struct HTMLSubsetTests {
    private func runs(_ note: String) -> [InlineRun] {
        guard case .paragraph(let runs)? = ReadingModel.blocks(for: note).first else { return [] }
        return runs
    }

    private func styled(_ text: String, _ style: InlineStyle) -> InlineRun {
        InlineRun(text: text, style: style)
    }

    @Test func stylesTextInsideInlineTags() {
        #expect(runs("a <b>b</b> <strong>c</strong> <i>d</i> <em>e</em>") == [
            InlineRun(text: "a "), styled("b", .bold), InlineRun(text: " "), styled("c", .bold), InlineRun(text: " "),
            styled("d", .italic), InlineRun(text: " "), styled("e", .italic),
        ])
        #expect(runs("<u>u</u><ins>i</ins><s>s</s><del>d</del>") == [
            styled("ui", .underline), styled("sd", .strikethrough),
        ])
        #expect(runs("H<sub>2</sub>O x<sup>2</sup> <kbd>Cmd</kbd>") == [
            InlineRun(text: "H"), styled("2", .subscript), InlineRun(text: "O x"), styled("2", .superscript),
            InlineRun(text: " "), styled("Cmd", .keyboard),
        ])
        #expect(runs("<code>let x</code> <mark>hi</mark>") == [
            InlineRun(text: "let x", kind: .code), InlineRun(text: " "), InlineRun(text: "hi", highlight: .plain),
        ])
    }

    @Test func nestsTagsAndMarkdown() {
        #expect(runs("<b>bold <i>both</i></b> *em <u>under</u>*") == [
            styled("bold ", .bold), styled("both", [.bold, .italic]), InlineRun(text: " "),
            styled("em ", .italic), styled("under", [.italic, .underline]),
        ])
        // A tag left open styles the rest of the paragraph, and an end tag nothing opened does nothing.
        #expect(runs("a <b>b\nc") == [InlineRun(text: "a "), styled("b", .bold), InlineRun(text: "\n", kind: .lineBreak, style: .bold), styled("c", .bold)])
        #expect(runs("x</b> y") == [InlineRun(text: "x y")])
        #expect(runs("a<BR>b<br/>c") == [
            InlineRun(text: "a"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "b"),
            InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "c"),
        ])
    }

    @Test func colorsSpans() {
        var red = InlineRun(text: "red")
        red.color = CSSColor(red: 1, green: 0, blue: 0)
        var marked = InlineRun(text: "marked")
        marked.color = CSSColor(red: 1, green: 1, blue: 1)
        marked.background = CSSColor(red: 46 / 255, green: 125 / 255, blue: 50 / 255)
        #expect(runs("<span style=\"color: red\">red</span> <span style='background-color:#2e7d32; color:#fff'>marked</span>") == [
            red, InlineRun(text: " "), marked,
        ])
        #expect(runs("<span style=\"font-size: 40px\">plain</span>") == [InlineRun(text: "plain")])
    }

    @Test func readsAHexColorAfterASpaceAsColorNotTag() {
        var red = InlineRun(text: "red")
        red.color = CSSColor(red: 1, green: 0, blue: 0)
        #expect(runs("A <span style=\"color: #ff0000\">red</span> word #tag") == [
            InlineRun(text: "A "), red, InlineRun(text: " word "), InlineRun(text: "#tag", kind: .tag("tag")),
        ])
    }

    @Test func readsCSSColors() {
        #expect(CSSColor(css: "#f00") == CSSColor(red: 1, green: 0, blue: 0))
        #expect(CSSColor(css: "#00ff0080") == CSSColor(red: 0, green: 1, blue: 0, opacity: 128 / 255))
        #expect(CSSColor(css: "rgb(0, 0, 255)") == CSSColor(red: 0, green: 0, blue: 1))
        #expect(CSSColor(css: "rgba(255,255,255,0.5)") == CSSColor(red: 1, green: 1, blue: 1, opacity: 0.5))
        #expect(CSSColor(css: "RebeccaPurple") == CSSColor(red: 0x66 / 255, green: 0x33 / 255, blue: 0x99 / 255))
        #expect(CSSColor(css: "var(--accent)") == nil)
        #expect(CSSColor(css: "#12") == nil)
    }

    @Test func keepsOnlySafeLinksAndImages() {
        #expect(runs("<a href=\"https://x.com\">web</a> <a href=\"Notes/A.md\">note</a>") == [
            InlineRun(text: "web", kind: .link(destination: "https://x.com")), InlineRun(text: " "),
            InlineRun(text: "note", kind: .link(destination: "Notes/A.md")),
        ])
        #expect(runs("<a href=\"javascript:alert(1)\" onclick=\"alert(2)\">no</a>") == [InlineRun(text: "no")])
        let embed = Embed(markdownDestination: "assets/pic.png", alt: "Pic|200")
        #expect(runs("see <img src=\"assets/pic.png\" alt=\"Pic\" width=\"200\" onerror=\"alert(1)\"> here") == [
            InlineRun(text: "see "), InlineRun(text: embed.displayText, kind: .embed(embed)), InlineRun(text: " here"),
        ])
        #expect(ReadingModel.blocks(for: "<img src=\"pic.png\" height=\"50\">\n") == [.embed(Embed(markdownDestination: "pic.png", alt: ""))])
        #expect(Embed(markdownDestination: "pic.png", alt: "").size == nil)
        #expect(ReadingModel.blocks(for: "<img src=\"pic.png\" width=\"80\" height=\"50\">\n")
            == [.embed(Embed(markdownDestination: "pic.png", alt: "|80x50"))])
        #expect(Embed(markdownDestination: "pic.png", alt: "|80x50").size == EmbedSize(width: 80, height: 50))
        #expect(runs("<img src=\"http://x.com/a.png\"> <img src=\"data:image/png;base64,AA\">")
            == [InlineRun(text: "<img src=\"http://x.com/a.png\"> <img src=\"data:image/png;base64,AA\">")])
    }

    @Test func showsOtherTagsAsWritten() {
        #expect(runs("a <script>alert(1)</script> <blink>b</blink>") == [InlineRun(text: "a <script>alert(1)</script> <blink>b</blink>")])
        #expect(ReadingModel.blocks(for: "<script>\nalert(1)\n</script>") == [.html("<script>\nalert(1)\n</script>\n")])
        #expect(ReadingModel.blocks(for: "<div>\n<iframe src=\"https://x.com\"></iframe>\n</div>")
            == [.html("<div>\n<iframe src=\"https://x.com\"></iframe>\n</div>\n")])
    }

    @Test func drawsBlocksWithMarkdownLeftAsWritten() {
        #expect(ReadingModel.blocks(for: "<div align=\"center\">\n**not bold** [[not a link]]\n<p>second &amp; <b>last</b></p>\n</div>") == [
            .paragraph([InlineRun(text: "**not bold** [[not a link]]")]),
            .paragraph([InlineRun(text: "second & "), styled("last", .bold)]),
        ])
        #expect(ReadingModel.blocks(for: "<p>one<br>two</p>") == [
            .paragraph([InlineRun(text: "one"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "two")]),
        ])
        // Tags and attributes in any case, and tags that close themselves.
        let embed = Embed(markdownDestination: "a.png", alt: "")
        #expect(ReadingModel.blocks(for: "<P>one<BR/>two<br />three</P>\n<IMG SRC=\"a.png\" />") == [
            .paragraph([
                InlineRun(text: "one"), InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "two"),
                InlineRun(text: "\n", kind: .lineBreak), InlineRun(text: "three"),
            ]),
            .embed(embed),
        ])
        // A blank line ends the HTML block, so what follows is Markdown again, and the end tag shows nothing.
        #expect(ReadingModel.blocks(for: "<div>\n\n**bold**\n\n</div>") == [.paragraph([styled("bold", .bold)])])
    }

    @Test func drawsDetailsAsADisclosure() {
        #expect(ReadingModel.blocks(for: "<details>\n<summary>More <b>info</b></summary>\nHidden text\n</details>") == [
            .details(summary: [InlineRun(text: "More "), styled("info", .bold)], blocks: [.paragraph([InlineRun(text: "Hidden text")])], isOpen: false),
        ])
        #expect(ReadingModel.blocks(for: "<details open><p>No summary</p></details>") == [
            .details(summary: [], blocks: [.paragraph([InlineRun(text: "No summary")])], isOpen: true),
        ])
    }
}
