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
}
