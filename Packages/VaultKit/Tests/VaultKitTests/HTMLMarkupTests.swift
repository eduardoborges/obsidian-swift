import Foundation
import Testing
@testable import VaultKit

/// The markup `html()` keeps for a table to draw.
@Suite struct HTMLMarkupTests {
    typealias Run = HTMLMarkup.Run

    @Test func keepsBoldItalicLinksAndLineBreaks() {
        let markup = HTMLMarkup(#"<b>Pago</b> em <em>12/11</em><br/>ver <a href="https://example.com">recibo</a>"#)
        #expect(markup.runs == [
            Run(text: "Pago", isBold: true),
            Run(text: " em "),
            Run(text: "12/11", isItalic: true),
            Run(text: "\nver "),
            Run(text: "recibo", link: URL(string: "https://example.com")),
        ])
        #expect(HTMLMarkup("<strong><i>os dois</i></strong>").runs == [Run(text: "os dois", isBold: true, isItalic: true)])
    }

    /// A slash at the end of an unquoted value is part of it, so `<a href=https://a.com/>` still opens a link.
    @Test func readsASlashAfterAnUnquotedValueAsPartOfIt() {
        #expect(HTMLMarkup("<a href=https://a.com/>x</a>").runs == [Run(text: "x", link: URL(string: "https://a.com/"))])
        #expect(HTMLMarkup("a<br/>b<br />c").plainText == "a\nb\nc")
        #expect(HTMLMarkup("<b>a<span style='color:#fff'/>b</b>").runs == [Run(text: "ab", isBold: true)])
    }

    @Test func nestsSpansWithColors() {
        let markup = HTMLMarkup("<span style='background:#eee'>Vence <span style=\"color: #CC092F\">hoje</span>!</span>")
        #expect(markup.runs == [
            Run(text: "Vence ", background: "#eee"),
            Run(text: "hoje", foreground: "#cc092f", background: "#eee"),
            Run(text: "!", background: "#eee"),
        ])
    }

    @Test func showsOtherTagsAsTheirText() {
        #expect(HTMLMarkup("<div>a <u>b</u></div><img src='x.png'><p>c</p>").plainText == "a bc")
        #expect(HTMLMarkup("1 < 2 &amp;&amp; 3 &gt; 2 &#8212; &#x2713;").plainText == "1 < 2 && 3 > 2 — ✓")
        #expect(HTMLMarkup("  muitos \n  espaços  ").plainText == "muitos espaços")
        // Only web and mail links are followed.
        #expect(HTMLMarkup("<a href='javascript:alert(1)'>x</a>").runs == [Run(text: "x")])
        // A tag left open ends with the text, and a stray closing tag does nothing.
        #expect(HTMLMarkup("</b><b>a").runs == [Run(text: "a", isBold: true)])
    }

    /// `html(escapeHTML(x))` shows x as written, in the cell and in the text that sorts and groups it.
    @Test func readsEachEntityOnce() {
        let escaped = "&amp;lt; &amp;gt; &amp;quot; &amp;#39; &amp;apos; &amp;nbsp; &amp;amp;"
        #expect(HTMLLabel.plainText(escaped) == "&lt; &gt; &quot; &#39; &apos; &nbsp; &amp;")
        #expect(HTMLLabel(escaped).text == HTMLMarkup(escaped).plainText)
        #expect(HTMLLabel.plainText("a&nbsp;b &#8212; c") == "a b — c")
    }

    /// The label real bases draw, with the style they write: one span with a background around the text.
    @Test func keepsTheSingleSpanLabel() {
        let html = "<span style='background:#cc092f;color:#fff;padding:2px 10px;border-radius:999px;font-size:0.85em;white-space:nowrap'>Conta de luz</span>"
        let label = HTMLLabel(html)
        #expect(label.background == "#cc092f")
        #expect(label.foreground == "#fff")
        #expect(label.markup.runs == [Run(text: "Conta de luz")])

        let nested = HTMLLabel("<span style='background:#2e7d32'><b>Pago</b> em 12/11</span>")
        #expect(nested.background == "#2e7d32")
        #expect(nested.markup.runs == [Run(text: "Pago", isBold: true), Run(text: " em 12/11")])
    }

    /// Two spans side by side aren't one label.
    @Test func drawsSiblingSpansAsStyledText() {
        let label = HTMLLabel("<span style='background:#2e7d32'>pago</span> e <span style='background:#cc092f'>aberto</span>")
        #expect(label.background == nil)
        #expect(label.markup.runs == [
            Run(text: "pago", background: "#2e7d32"),
            Run(text: " e "),
            Run(text: "aberto", background: "#cc092f"),
        ])
    }
}
