import Testing
@testable import VaultKit

/// The expected Markdown is what Obsidian 1.15 pastes for the same HTML: its Turndown bundle and rules, run in a DOM.
@Suite struct HTMLToMarkdownTests {
    private func markdown(_ html: String) -> String {
        HTMLToMarkdown.markdown(fromHTML: html)
    }

    // MARK: Blocks and inline styles

    @Test func headingsAndParagraphs() {
        #expect(markdown("<h1>One</h1><h2>Two</h2><h6>Six</h6><p>First paragraph.</p><p>Second   paragraph\nwith a break.</p>")
            == "# One\n\n## Two\n\n###### Six\n\nFirst paragraph.\n\nSecond paragraph with a break.")
    }

    @Test func boldItalicStrikethroughHighlightAndCode() {
        #expect(markdown("<p><strong>strong</strong> <b>b</b> <em>em</em> <i>i</i> <s>s</s> <del>del</del> <strike>strike</strike> <mark>mark</mark> <code>code</code></p>")
            == "**strong** **b** _em_ _i_ ~~s~~ ~~del~~ strike ==mark== `code`")
    }

    @Test func spacesInsideInlineStylesMoveOutside() {
        #expect(markdown("<p>a<b> bold </b>b <em> spaced</em> c<strong>x </strong>d<i> </i>e</p>") == "a **bold** b _spaced_ c**x** d e")
    }

    @Test func inlineCodeFencesItsBackticks() {
        #expect(markdown("<p><code>a`b</code> <code>``x``</code> <code> padded </code></p>") == "``a`b`` ` ``x`` ` `padded`")
    }

    @Test func lineBreaksAndRules() {
        #expect(markdown("<p>line1<br>line2</p><hr><p>after</p>") == "line1  \nline2\n\n---\n\nafter")
    }

    @Test func blockquotes() {
        #expect(markdown("<blockquote><p>One</p><p>Two</p><blockquote>Inner</blockquote></blockquote>") == "> One\n> \n> Two\n> \n> > Inner")
    }

    // MARK: Links and images

    @Test func links() {
        #expect(markdown(##"<p><a href="https://example.com/a b(c)" title="The &quot;docs&quot;">docs</a>, <a>no address</a> and <a href="#part">a part</a></p>"##)
            == #"[docs](https://example.com/a%20b\(c\) "The \"docs\""), no address and [a part](#part)"#)
    }

    @Test func images() {
        #expect(markdown(#"<p><img src="https://example.com/x y.png" alt="Logo" title="Our logo"> <img alt="no source"></p>"#)
            == #"![Logo](https://example.com/x%20y.png "Our logo")"#)
    }

    @Test func addressesThatRunScriptsLoseTheirLink() {
        #expect(markdown(#"<a href="javascript:alert(1)">js</a> <a href=" JaVaScRiPt:x">js2</a> <a href="data:text/html,x">data</a> <img src="data:image/png;base64,AA"> <a href="obsidian://open?vault=x">obs</a>"#)
            == "js js2 data ![](data:image/png;base64,AA) [obs](obsidian://open?vault=x)")
    }

    // MARK: Lists

    @Test func bulletAndNumberedLists() {
        #expect(markdown(#"<ul><li>one</li><li>two</li></ul><ol start="3"><li>three</li><li>four</li></ol>"#) == "- one\n- two\n\n3. three\n4. four")
    }

    @Test func nestedListsIndentFourSpaces() {
        #expect(markdown("<ul><li>a<ul><li>a1<ol><li>deep</li></ol></li><li>a2</li></ul></li><li>b</li></ul>")
            == "- a\n    - a1\n        1. deep\n    - a2\n- b")
    }

    @Test func taskLists() {
        #expect(markdown(#"<ul class="contains-task-list"><li class="task-list-item"><input type="checkbox" disabled> open</li><li class="task-list-item"><input type="checkbox" checked disabled> done</li></ul>"#)
            == "- [ ]  open\n- [x]  done")
    }

    // MARK: Code blocks

    @Test func codeBlocksAreFencedWithTheirLanguage() {
        #expect(markdown("<pre><code class=\"hljs language-python\">def f():\n    return 1\n</code></pre>") == "```python\ndef f():\n    return 1\n```")
        #expect(markdown("<div class=\"highlight highlight-source-shell\"><pre>npm install\nnpm test</pre></div>") == "```shell\nnpm install\nnpm test\n```")
    }

    @Test func fenceIsLongerThanAnyInTheCode() {
        #expect(markdown("<pre><code>```\ninner\n</code></pre>") == "````\n```\ninner\n````")
    }

    @Test func preWithoutCodeKeepsItsSpacesButGetsNoFence() {
        #expect(markdown("<pre>plain   pre\n  text</pre>") == "plain   pre\n  text")
    }

    // MARK: Tables

    @Test func tableWithHeaderAndAlignment() {
        #expect(markdown(#"<table><thead><tr><th>Name</th><th align="center">Kind</th><th align="right">Size</th></tr></thead><tbody><tr><td>app</td><td><b>binary</b></td><td>12 MB</td></tr></tbody></table>"#)
            == "|Name|Kind|Size|\n|---|:-:|--:|\n|app|**binary**|12 MB|")
    }

    @Test func tableWithoutHeaderGetsAnEmptyOne() {
        #expect(markdown("<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>") == "|   |   |\n|---|---|\n|a|b|\n|c|d|")
    }

    @Test func tableCellsEscapePipesAndJoinLines() {
        #expect(markdown(#"<table><tr><th colspan="2">a|b</th></tr><tr><td><p>p1</p><p>p2</p></td><td>x<br>y</td></tr></table>"#)
            == "|a\\|b|   |\n|---|---|\n|p1<br><br>p2|x  <br>y|")
    }

    // MARK: What goes and what stays

    @Test func scriptsStylesAndTitlesGoWithTheirText() {
        #expect(markdown("<p>keep</p><script>if (a<b) { document.write('<p>no</p>') }</script><style>p { color: red }</style><title>Page</title><noscript>no</noscript>")
            == "keep")
    }

    @Test func attributeValuesAreCleanedAsDOMPurifyDoes() {
        #expect(markdown(#"<a href="  https://x.y/  " title="  t  ">l</a> <img src=" p.png " alt=" A "> <code class=" language-js ">c</code>"#)
            == #"[l](https://x.y/ "t") ![A](p.png) `c`"#)
        #expect(markdown(#"<img src="a.png" alt="x-->y"> <a href="u" title="a</title>b">t</a>"#) == "![](a.png) [t](u)")
    }

    @Test func iframeHoldingMarkupGoesWithIt() {
        #expect(markdown("<p>a</p><iframe><p>x</p></iframe><p>b</p>") == "a\n\nb")
        #expect(markdown("<p>a</p><iframe>plain words</iframe><p>b</p>") == "a\n\nplain words\n\nb")
    }

    @Test func unknownTagsLeaveTheirText() {
        #expect(markdown(#"<p><span>span</span> <font color="red">font</font> <x-widget>widget</x-widget></p><section>section</section>"#)
            == "span font widget\n\nsection")
    }

    @Test func characterReferences() {
        #expect(markdown("<p>&amp; &lt;tag&gt; &quot; &#39; &copy; &mdash; &#8212; &#x2014; &hellip; &euro; &unknown;</p>")
            == "& <tag> \" ' © — — — … € &unknown;")
    }

    // MARK: Markup as browsers and pages write it

    @Test func chromeClipboard() {
        #expect(markdown(#"<meta charset='utf-8'><h1 style="margin: 0px;">Title</h1><p style="margin: 0px;">Body <a href="https://example.com/" style="color: blue;">link</a><span>&nbsp;</span>end.</p><ul style="padding: 0px;"><li>one</li><li>two</li></ul>"#)
            == "# Title\n\nBody [link](https://example.com/)\u{00A0}end.\n\n- one\n- two")
    }

    @Test func wholeDocument() {
        #expect(markdown("<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>Page</title>\n<style>\nbody { color: red }\n</style>\n</head>\n<body>\n<!--StartFragment--><h2>Doc</h2>\n<p>Text</p><!--EndFragment-->\n</body>\n</html>")
            == "## Doc\n\nText")
    }

    @Test func endTagsHTMLLetsPagesLeaveOut() {
        #expect(markdown("<p>one<p>two<ul><li>a<li>b</ul><table><tr><td>c<td>d<tr><td>e<td>f</table>")
            == "one\n\ntwo\n\n- a\n- b\n\n|   |   |\n|---|---|\n|c|d|\n|e|f|")
    }

    @Test func deepNestingKeepsItsText() {
        let html = String(repeating: "<div><span>", count: 600) + "deep text" + String(repeating: "</span></div>", count: 600)
        #expect(markdown(html) == "deep text")
    }

    // MARK: Pasting

    @Test func pastedHTMLTurnsIntoMarkdown() {
        #expect(HTMLToMarkdown.pasted("<p><b>bold</b></p>", plainText: "bold", hasPicture: false) == "**bold**")
    }

    @Test func aBrowsersCopyLinkPastesAsALinkToItself() {
        let html = #"<meta charset='utf-8'><a href="https://example.com">https://example.com</a>"#
        #expect(HTMLToMarkdown.pasted(html, plainText: "https://example.com", hasPicture: false) == "[https://example.com](https://example.com)")
    }

    @Test func obsidiansOwnCopyPastesItsText() {
        // Obsidian puts a note's Markdown on the pasteboard as text, with HTML marked as its own.
        #expect(HTMLToMarkdown.pasted("<!-- obsidian --><p><b>x</b></p>", plainText: "**x**", hasPicture: false) == nil)
        #expect(HTMLToMarkdown.pasted("<!-- obsidian --><p><b>x</b></p>", plainText: nil, hasPicture: false) == "**x**")
    }

    @Test func imageThatCameWithAPicturePastesThePicture() {
        let html = #"<meta charset='utf-8'><img src="https://example.com/p.png"/>"#
        #expect(HTMLToMarkdown.pasted(html, plainText: nil, hasPicture: true) == nil)
        #expect(HTMLToMarkdown.pasted(html, plainText: nil, hasPicture: false) == "![](https://example.com/p.png)")
        #expect(HTMLToMarkdown.pasted("<img src=x> caption", plainText: nil, hasPicture: true) == "![](x) caption")
    }

    @Test func htmlWithNothingToWritePastesTheText() {
        #expect(HTMLToMarkdown.pasted("<style>p {}</style><script>x()</script>", plainText: "", hasPicture: false) == nil)
    }
}
