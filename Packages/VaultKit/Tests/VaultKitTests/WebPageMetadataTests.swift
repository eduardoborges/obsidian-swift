import Foundation
import Testing
@testable import VaultKit

@Suite struct WebPageMetadataTests {
    private let page = URL(string: "https://obsidian.md/blog/canvas/")!

    @Test func readsTheTitleAndIcon() {
        let html = """
        <!doctype html>
        <html lang="en"><head>
          <meta charset="utf-8">
          <TITLE data-x="1">
            Obsidian &amp; Canvas &#8211; a &#x201C;board&#x201D;
          </TITLE>
          <link rel="stylesheet" href="/style.css">
          <link rel="icon" type="image/png" href="../favicon-32.png">
        </head><body><title>Not this one</title></body></html>
        """
        let metadata = WebPageMetadata(html: html, url: page)
        #expect(metadata.title == "Obsidian & Canvas – a “board”")
        #expect(metadata.iconURL?.absoluteString == "https://obsidian.md/blog/favicon-32.png")
    }

    @Test func fallsBackToTheOpenGraphTitle() {
        let html = #"<head><meta content='Only &quot;og&quot;' property="og:title"><title>  </title></head>"#
        #expect(WebPageMetadata(html: html, url: page).title == "Only \"og\"")
        #expect(WebPageMetadata(html: "<p>No head at all</p>", url: page).title == nil)
    }

    @Test func readsIconRelationsInAnyForm() {
        func icon(_ link: String) -> String? {
            WebPageMetadata(html: "<head>\(link)</head>", url: page).iconURL?.absoluteString
        }
        #expect(icon(#"<link rel="shortcut icon" href="https://cdn.example.com/i.ico">"#) == "https://cdn.example.com/i.ico")
        #expect(icon(#"<LINK HREF=/i.svg REL=ICON>"#) == "https://obsidian.md/i.svg")
        #expect(icon(#"<link rel="apple-touch-icon" href="/touch.png"><link rel="icon" href="/small.png">"#) == "https://obsidian.md/small.png")
        #expect(icon(#"<link rel="apple-touch-icon" href="/touch.png">"#) == "https://obsidian.md/touch.png")
        // Without one, browsers ask the site for its favicon.
        #expect(icon("") == "https://obsidian.md/favicon.ico")
        #expect(WebPageMetadata(html: "", url: URL(string: "file:///tmp/page.html")!).iconURL == nil)
    }

    @Test func decodesEntities() {
        #expect(WebPageMetadata.decodingEntities("a &lt;b&gt; &amp;amp; &#39;c&#x27; &nbsp;d") == "a <b> &amp; 'c' \u{00A0}d")
        // Entities it doesn't know, and ones that aren't characters, stay as written.
        #expect(WebPageMetadata.decodingEntities("&unknown; &#xD800; & alone") == "&unknown; &#xD800; & alone")
    }
}
