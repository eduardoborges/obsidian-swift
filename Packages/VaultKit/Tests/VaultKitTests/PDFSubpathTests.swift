import Foundation
import Testing
@testable import VaultKit

@Suite struct PDFSubpathTests {
    @Test func readsAPageAHeightOrBoth() {
        #expect(PDFSubpath("page=3") == PDFSubpath(page: 3))
        #expect(PDFSubpath("height=400") == PDFSubpath(height: 400))
        #expect(PDFSubpath("page=3&height=400") == PDFSubpath(page: 3, height: 400))
        #expect(PDFSubpath("height=400&page=3") == PDFSubpath(page: 3, height: 400))
        #expect(PDFSubpath("#page=12") == PDFSubpath(page: 12))
        #expect(PDFSubpath(" page = 2 & height = 300 ") == PDFSubpath(page: 2, height: 300))
        #expect(PDFSubpath("PAGE=2") == PDFSubpath(page: 2))
    }

    @Test func opensThePageOfACopiedSelection() {
        #expect(PDFSubpath("page=3&selection=4,0,4,12") == PDFSubpath(page: 3))
        #expect(PDFSubpath("page=5&annotation=120R") == PDFSubpath(page: 5))
        #expect(PDFSubpath("selection=4,0,4,12") == PDFSubpath())
    }

    @Test(arguments: ["", "page", "page=", "page=0", "page=-2", "page=abc", "page=x2", "height=0", "height=page", "height=auto",
                      "page=99999999999999999999", "Intro", "^bloco"])
    func skipsWhatIsNotAPositiveNumber(_ text: String) {
        #expect(PDFSubpath(text) == PDFSubpath())
    }

    /// Obsidian reads both with `parseInt`, which stops at the first character that isn't a digit.
    @Test func readsTheNumberAValueStartsWith() {
        #expect(PDFSubpath("height=400px") == PDFSubpath(height: 400))
        #expect(PDFSubpath("page=2.5") == PDFSubpath(page: 2))
        #expect(PDFSubpath("page=+3&height=250.9") == PDFSubpath(page: 3, height: 250))
        #expect(PDFSubpath("page=4abc") == PDFSubpath(page: 4))
    }

    @Test func keepsTheFirstOfARepeatedKey() {
        #expect(PDFSubpath("page=2&page=5") == PDFSubpath(page: 2))
        #expect(PDFSubpath("page=x&page=5") == PDFSubpath(page: 5))
    }

    @Test func readsTheSubpathNavigationCarries() {
        #expect(PDFSubpath(LinkSubpath("page=3&height=400")) == PDFSubpath(page: 3, height: 400))
        #expect(PDFSubpath(LinkSubpath("page=3#height=400")) == PDFSubpath(page: 3, height: 400))
        #expect(PDFSubpath(LinkSubpath("^bloco")) == PDFSubpath())
        #expect(PDFSubpath(nil) == PDFSubpath())
    }

    @Test func readsThePageOfAWikilinkOrMarkdownLink() throws {
        let pieces = InlineScanner.pieces(of: "[[manual.pdf#page=2&selection=4,0,4,12|a seleção copiada]]")
        guard case .match(.wikiLink(let link)) = pieces.first else {
            Issue.record("expected a link")
            return
        }
        #expect(link.displayText == "a seleção copiada")
        #expect(PDFSubpath(link.subpath) == PDFSubpath(page: 2))

        let markdown = try #require(MarkdownLinkDestination("Anexos/manual.pdf#page=3"))
        #expect(markdown.path == "Anexos/manual.pdf")
        #expect(PDFSubpath(markdown.subpath) == PDFSubpath(page: 3))
    }

    @Test func readsTheSubpathOfAnEmbed() throws {
        let pieces = InlineScanner.pieces(of: "![[Laudo.pdf#page=3&height=400]]")
        guard case .match(.wikiLink(let link)) = pieces.first else {
            Issue.record("expected a link")
            return
        }
        let embed = Embed(link)
        #expect(embed.kind == .pdf)
        #expect(PDFSubpath(try #require(embed.subpath)) == PDFSubpath(page: 3, height: 400))

        let markdown = Embed(markdownDestination: "Anexos/Laudo%20final.pdf#page=2&height=250", alt: "")
        #expect(PDFSubpath(try #require(markdown.subpath)) == PDFSubpath(page: 2, height: 250))
    }

    @Test func keepsThePageThroughTheURLAClickedLinkCarries() throws {
        for heading in ["page=3&height=400", "height=400&page=3", "page=2&selection=4,0,4,12"] {
            let url = try #require(NoteLink.wiki(WikiLink(target: "Anexos/manual.pdf", heading: heading)).url)
            guard case .wiki(let link) = NoteLink(url: url) else {
                Issue.record("expected a wikilink from \(url)")
                continue
            }
            #expect(link.target == "Anexos/manual.pdf")
            #expect(link.heading == heading)
        }

        let url = try #require(NoteLink.url(forMarkdownDestination: "Anexos/manual.pdf#page=3&height=400"))
        guard case .path(let destination) = NoteLink(url: url) else {
            Issue.record("expected a path from \(url)")
            return
        }
        #expect(PDFSubpath(try #require(MarkdownLinkDestination(destination)).subpath) == PDFSubpath(page: 3, height: 400))
    }

    @Test func writesTheTextAfterTheHash() {
        #expect(PDFSubpath(page: 3).text == "page=3")
        #expect(PDFSubpath(height: 400).text == "height=400")
        #expect(PDFSubpath(page: 3, height: 400).text == "page=3&height=400")
        #expect(PDFSubpath().text == "")
        #expect(PDFSubpath(PDFSubpath(page: 7, height: 90).text) == PDFSubpath(page: 7, height: 90))
    }

    /// As Obsidian's Copy Link to Page writes it, with the file's name and the page as the text.
    @Test func linksToAPageTheWayTheVaultLinks() throws {
        let files = vaultFiles(["Anexos/Manual do app.pdf", "Notas/Leitura.md"])
        let pdf = try #require(files.first { $0.path == "Anexos/Manual do app.pdf" })
        let wiki = LinkFormatter(resolver: LinkResolver(tree: files))
        #expect(wiki.link(toPage: 4, of: pdf, from: "") == "[[Manual do app.pdf#page=4|Manual do app, page 4]]")
        let markdown = LinkFormatter(resolver: LinkResolver(tree: files), format: .absolute, usesMarkdownLinks: true)
        #expect(markdown.link(toPage: 4, of: pdf, from: "") == "[Manual do app, page 4](Anexos/Manual%20do%20app.pdf#page=4)")
    }
}

@Suite struct PDFEmbedHeightTests {
    @Test func isOnePageTallWithoutAHeight() {
        #expect(PDFSubpath("page=3").embedHeight == .onePage)
        #expect(PDFSubpath("height=300").embedHeight == .points(300))
        #expect(PDFSubpath("height=40").embedHeight == .points(40))
    }

    /// A4 at 700 points wide is about 990 points tall, a whole page as in Obsidian.
    @Test func fitsOnePageToTheWidth() {
        let a4 = PDFPageFit(pageSize: CGSize(width: 595, height: 842))
        #expect(PDFEmbedHeight.onePage.pagesHeight(width: 700, fit: a4) == 991)
        #expect(PDFEmbedHeight.onePage.pagesHeight(width: 350, fit: a4) == 496)
        let landscape = PDFPageFit(pageSize: CGSize(width: 842, height: 595))
        #expect(PDFEmbedHeight.onePage.pagesHeight(width: 700, fit: landscape) == 495)
    }

    /// PDFKit's own numbers for a 420 × 595 page with its default page break margins: at 600 points wide it
    /// scales by 600 / 428 and shows the page 834 points tall, 847 with its margins.
    @Test func countsThePageBreakMarginsAsPDFKitDoes() {
        let fit = PDFPageFit(pageSize: CGSize(width: 420, height: 595), horizontalMargins: 8, verticalMargins: 9.5)
        #expect(abs(fit.pageHeight(fittingWidth: 600) - 847.43) < 0.01)
        var twoUp = fit
        twoUp.pagesAcross = 2
        #expect(abs(twoUp.pageHeight(fittingWidth: 600) - 423.71) < 0.01)
    }

    @Test func keepsTheHeightALinkAsksFor() {
        #expect(PDFEmbedHeight.points(300).pagesHeight(width: 700, fit: .a4) == 300)
        #expect(PDFEmbedHeight.points(300).pagesHeight(width: 200, fit: .a4) == 300)
    }

    @Test func hasNoHeightWithoutAWidth() {
        #expect(PDFEmbedHeight.onePage.pagesHeight(width: 0, fit: .a4) == 0)
        #expect(PDFPageFit(pageSize: .zero).pageHeight(fittingWidth: 600) == 0)
    }
}

@Suite struct PDFFindOptionsTests {
    @Test func ignoresCaseAndDiacriticsUntilAskedNotTo() {
        #expect(PDFFindOptions().compareOptions == [.caseInsensitive, .diacriticInsensitive])
        #expect(PDFFindOptions(matchesCase: true).compareOptions == [.diacriticInsensitive])
        #expect(PDFFindOptions(matchesDiacritics: true).compareOptions == [.caseInsensitive])
        #expect(PDFFindOptions(matchesCase: true, matchesDiacritics: true).compareOptions == [])
    }

    private func matches(_ query: String, in text: String, _ options: PDFFindOptions) -> [String] {
        let page = text as NSString
        return options.ranges(of: query, in: page).map(page.substring)
    }

    @Test func keepsOnlyWholeWordsWhenAsked() {
        let text = "O café da cafeteria, um Cafe e o CAFÉ."
        #expect(matches("café", in: text, PDFFindOptions()) == ["café", "cafe", "Cafe", "CAFÉ"])
        #expect(matches("café", in: text, PDFFindOptions(matchesWholeWords: true)) == ["café", "Cafe", "CAFÉ"])
        #expect(matches("café", in: text, PDFFindOptions(matchesCase: true, matchesWholeWords: true, matchesDiacritics: true)) == ["café"])
    }

    @Test func needsNoBoundaryNextToPunctuation() {
        #expect(matches("-x", in: "a-x b", PDFFindOptions(matchesWholeWords: true)) == ["-x"])
        #expect(matches("café,", in: "o café, e", PDFFindOptions(matchesWholeWords: true)) == ["café,"])
        #expect(matches("ab", in: "ab_ ab1 ab", PDFFindOptions(matchesWholeWords: true)) == ["ab", "ab"])
    }

    @Test func findsAWholeWordThatStartsInsideARejectedMatch() {
        #expect(PDFFindOptions(matchesWholeWords: true).ranges(of: "ab ab", in: "xab ab ab") == [NSRange(location: 4, length: 5)])
        #expect(matches("aa", in: "aaa aa", PDFFindOptions(matchesWholeWords: true)) == ["aa"])
        #expect(matches("é", in: "cé é", PDFFindOptions(matchesWholeWords: true)) == ["é"])
    }

    @Test func findsEveryMatchInOrderWithoutOverlaps() {
        #expect(matches("aa", in: "aaaa a", PDFFindOptions()) == ["aa", "aa"])
        #expect(PDFFindOptions().ranges(of: "", in: "texto") == [])
        #expect(PDFFindOptions().ranges(of: "x", in: "") == [])
        #expect(PDFFindOptions().ranges(of: "café", in: "Um CAFE e um café") == [NSRange(location: 3, length: 4), NSRange(location: 13, length: 4)])
    }

    @Test func countsDigitsAndLettersPastTheBasicPlane() {
        #expect(matches("12", in: "123 12 a12", PDFFindOptions(matchesWholeWords: true)) == ["12"])
        #expect(matches("x", in: "𝐀x x", PDFFindOptions(matchesWholeWords: true)) == ["x"])
    }
}

@Suite struct MediaFixtureTests {
    @Test func embedsEveryKindOfMediaInTheFixtureNote() throws {
        let path = "PDF e mídia.md"
        let text = try NoteStore.load(sampleVault.appending(path: path)).text
        let embeds = ReadingModel.embeds(in: ReadingModel.blocks(for: text))
        let resolver = LinkResolver(tree: try VaultScanner.scan(sampleVault))
        let files = embeds.map { resolver.resolve($0, from: path).map { EmbedKind(file: $0) } }

        #expect(embeds.map(\.displayText) == [
            "manual.pdf", "manual.pdf › page=3&height=300", "manual.pdf › height=240", "exame.pdf", "Manual",
            "demo.mp4", "clipe.mkv", "nota de voz.m4a", "dados.csv", "sumiu.pdf",
        ])
        #expect(files == [.pdf, .pdf, .pdf, .pdf, .pdf, .video, .video, .audio, .other, nil])
        #expect(embeds.map { $0.subpath.map(PDFSubpath.init) ?? PDFSubpath() } == [
            PDFSubpath(), PDFSubpath(page: 3, height: 300), PDFSubpath(height: 240), PDFSubpath(), PDFSubpath(page: 2),
            PDFSubpath(), PDFSubpath(), PDFSubpath(), PDFSubpath(), PDFSubpath(),
        ])
    }
}
