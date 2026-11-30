import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteLinkTests {
    @Test(arguments: [
        WikiLink(target: "Roteiro do app"),
        WikiLink(target: "Saúde/Treino", heading: "Semana atual"),
        WikiLink(target: "C# & F#?", heading: "a/b=c"),
    ])
    func wikiLinksSurviveTheURLRoundTrip(link: WikiLink) throws {
        let url = try #require(NoteLink.wiki(link).url)
        #expect(NoteLink(url: url) == .wiki(link))
    }

    @Test(arguments: ["ideia", "ideia/visual", "café_2026", "a&b=c"])
    func tagsSurviveTheURLRoundTrip(name: String) throws {
        let url = try #require(NoteLink.tag(name).url)
        #expect(NoteLink(url: url) == .tag(name))
    }

    @Test func markdownPathsStayInsideTheVault() throws {
        let url = try #require(NoteLink.url(forMarkdownDestination: "Projetos/Roteiro%20do%20app.md"))
        #expect(NoteLink(url: url) == .path("Projetos/Roteiro%20do%20app.md"))
        let heading = try #require(NoteLink.url(forMarkdownDestination: "Treino.md#Semana%20atual"))
        #expect(NoteLink(url: heading) == .path("Treino.md#Semana%20atual"))
    }

    @Test func webLinksOpenInTheBrowser() throws {
        let url = try #require(NoteLink.url(forMarkdownDestination: "https://obsidian.md"))
        #expect(url.scheme == "https")
        #expect(NoteLink(url: url) == nil)
    }

    @Test func obsidianLinksStayInTheApp() throws {
        let url = try #require(NoteLink.url(forMarkdownDestination: "obsidian://open?vault=Notas&file=Treino"))
        #expect(NoteLink(url: url) == .uri(url))
        #expect(NoteLink.uri(url).url == url)
        let own = try #require(URL(string: "OBSIDIAN-SWIFT://search?query=x"))
        #expect(NoteLink(url: own) == .uri(own))
    }

    @Test func keepsTheEscapesOfALinkWrittenByHand() throws {
        // A raw accent next to an escape, as typed in a note.
        let url = try #require(NoteLink.url(forMarkdownDestination: "obsidian://open?vault=Notas&file=Diário%2FNota%23Plano"))
        let uri = try ObsidianURI(parsing: url.absoluteString)
        #expect(uri.action == .open(.file("Diário/Nota#Plano")))
        let brackets = try #require(NoteLink.url(forMarkdownDestination: "obsidian://open?vault=Notas&file=Diário%2F[x]"))
        #expect(try ObsidianURI(parsing: brackets.absoluteString).action == .open(.file("Diário/[x]")))
        let web = try #require(NoteLink.url(forMarkdownDestination: "https://example.com/a b?q=100%"))
        #expect(web.scheme == "https")
        // A web host with an accent stays the punycode one the browser needs.
        #expect(NoteLink.url(forMarkdownDestination: "https://pão.example/á b")?.absoluteString
            == "https://xn--po-sia.example/%C3%A1%20b")
    }
}
