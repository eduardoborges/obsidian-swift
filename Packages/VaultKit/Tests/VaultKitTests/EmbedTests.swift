import Foundation
import Testing
@testable import VaultKit

@Suite struct EmbedSizeTests {
    @Test func readsAWidthOrBothSides() {
        #expect(EmbedSize("300") == EmbedSize(width: 300))
        #expect(EmbedSize("640x480") == EmbedSize(width: 640, height: 480))
    }

    @Test(arguments: ["", "x", "300x", "x480", "300px", "30 0", "3x4x5", "0", "640x0", "-3", "١٢٣", "alias"])
    func rejectsAnythingElse(_ text: String) {
        #expect(EmbedSize(text) == nil)
    }

    @Test func isASizeOnlyOnAnImageEmbed() {
        let sized = WikiLink(target: "Anexos/foto.PNG", alias: "300", isEmbed: true)
        #expect(sized.size == EmbedSize(width: 300))
        #expect(sized.displayText == "Anexos/foto.PNG")

        let link = WikiLink(target: "foto.png", alias: "300")
        #expect(link.size == nil)
        #expect(link.displayText == "300")

        let note = WikiLink(target: "Notas de 2026", alias: "2026", isEmbed: true)
        #expect(note.size == nil)
        #expect(note.displayText == "2026")
    }

    @Test func parsesTheSizeOutOfAWikiLink() {
        let pieces = InlineScanner.pieces(of: "![[grafico.png|640x480]]")
        guard case .match(.wikiLink(let link)) = pieces.first else {
            Issue.record("expected a link")
            return
        }
        #expect(link.size == EmbedSize(width: 640, height: 480))
    }

    @Test func keepsTheNaturalWidthUnderTheLimit() {
        let natural = CGSize(width: 400, height: 200)
        #expect(EmbedSize.displaySize(natural: natural, requested: nil, maxWidth: 720) == CGSize(width: 400, height: 200))
        #expect(EmbedSize.displaySize(natural: CGSize(width: 1440, height: 900), requested: nil, maxWidth: 720) == CGSize(width: 720, height: 450))
    }

    @Test func aWidthKeepsTheRatio() {
        let natural = CGSize(width: 400, height: 200)
        #expect(EmbedSize.displaySize(natural: natural, requested: EmbedSize(width: 300), maxWidth: 720) == CGSize(width: 300, height: 150))
        #expect(EmbedSize.displaySize(natural: natural, requested: EmbedSize(width: 1000), maxWidth: 720) == CGSize(width: 720, height: 360))
    }

    @Test func bothSidesShrinkTogether() {
        let natural = CGSize(width: 400, height: 200)
        #expect(EmbedSize.displaySize(natural: natural, requested: EmbedSize(width: 100, height: 145), maxWidth: 720) == CGSize(width: 100, height: 145))
        #expect(EmbedSize.displaySize(natural: natural, requested: EmbedSize(width: 1440, height: 400), maxWidth: 720) == CGSize(width: 720, height: 200))
    }
}

@Suite struct EmbedTargetTests {
    @Test func classifiesByExtension() {
        #expect(["avif", "bmp", "gif", "jpeg", "JPG", "png", "svg", "webp"].allSatisfy { EmbedKind(fileExtension: $0) == .image })
        #expect(EmbedKind(fileExtension: "pdf") == .pdf)
        #expect(["mkv", "mov", "mp4", "ogv", "webm"].allSatisfy { EmbedKind(fileExtension: $0) == .video })
        #expect(["flac", "m4a", "mp3", "oga", "ogg", "opus", "OPUS", "wav", "3gp"].allSatisfy { EmbedKind(fileExtension: $0) == .audio })
        #expect(EmbedKind(fileExtension: "md") == .note)
        #expect(EmbedKind(fileExtension: "base") == .base)
        #expect(EmbedKind(fileExtension: "canvas") == .canvas)
        #expect(EmbedKind(fileExtension: "json") == .other)
    }

    @Test func aLinkWithoutAnExtensionNamesANote() {
        #expect(Embed(WikiLink(target: "Treino", heading: "Semana atual", isEmbed: true)).kind == .note)
        #expect(Embed(WikiLink(target: "Pasta.v2/Treino", isEmbed: true)).kind == .note)
        #expect(Embed(WikiLink(target: "Guias.base", heading: "Pendentes", isEmbed: true)).kind == .base)
        #expect(Embed(WikiLink(target: "Laudo.pdf", isEmbed: true)).kind == .pdf)
    }

    @Test func classifiesVaultFiles() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let kind = { (path: String) in tree.item(atPath: path).map(EmbedKind.init(file:)) }
        #expect(kind("Leituras.base") == .base)
        #expect(kind("Leituras/Duna.md") == .note)
        #expect(kind("Anexos/grafico-cargas.png") == .image)
    }

    @Test func readsASizeAtTheEndOfTheAltText() {
        let embed = Embed(markdownDestination: "https://example.com/engelbart.jpg", alt: "Engelbart|100x145")
        #expect(embed.size == EmbedSize(width: 100, height: 145))
        #expect(embed.source == .markdown(destination: "https://example.com/engelbart.jpg", alt: "Engelbart"))
        #expect(embed.displayText == "Engelbart")

        #expect(Embed(markdownDestination: "a.png", alt: "|300").size == EmbedSize(width: 300))
        #expect(Embed(markdownDestination: "a.png", alt: "300").size == EmbedSize(width: 300))
        #expect(Embed(markdownDestination: "a.png", alt: "300").displayText == "a.png")
        #expect(Embed(markdownDestination: "a.png", alt: "Gráfico | cargas").size == nil)
    }

    @Test func writesAMissingEmbedTheWayTheNoteDoes() {
        #expect(Embed(WikiLink(target: "faltando.png", alias: "300", isEmbed: true)).linkText == "![[faltando.png]]")
        #expect(Embed(WikiLink(target: "Treino", heading: "Semana atual", isEmbed: true)).linkText == "![[Treino#Semana atual]]")
        #expect(Embed(markdownDestination: "Anexos/x.png", alt: "Gráfico|300").linkText == "![Gráfico](Anexos/x.png)")
    }

    @Test func knowsWebImagesFromVaultPaths() {
        let web = Embed(markdownDestination: "https://example.com/chart", alt: "")
        #expect(web.remoteURL == URL(string: "https://example.com/chart"))
        #expect(web.kind == .image)

        let local = Embed(markdownDestination: "Anexos/Laudo%20final.pdf#page=2", alt: "")
        #expect(local.remoteURL == nil)
        #expect(local.kind == .pdf)
        #expect(local.subpath == "page=2")
        #expect(local.displayText == "Anexos/Laudo final.pdf")
        #expect(Embed(markdownDestination: "file:///tmp/x.png", alt: "").remoteURL == nil)
    }

    @Test func aDataURIIsAnImageWithoutItsTextAsAName() {
        let destination = "data:image/png;base64,iVBORw0KGgo="
        let embed = Embed(markdownDestination: destination, alt: "")
        #expect(embed.remoteURL == URL(string: destination))
        #expect(embed.kind == .image)
        #expect(embed.displayText == "")
        #expect(Embed(markdownDestination: destination, alt: "Captura").displayText == "Captura")

        #expect(ReadingModel.blocks(for: "![](\(destination)) depois") == [.paragraph([
            InlineRun(text: "", kind: .embed(embed)),
            InlineRun(text: " depois"),
        ])])
    }

    @Test func resolvesMarkdownImagesByPathThenByName() throws {
        let resolver = LinkResolver(tree: try VaultScanner.scan(sampleVault))
        #expect(resolver.resolve(Embed(markdownDestination: "Anexos/grafico-cargas.png", alt: ""), from: "Projetos/Referências.md")?.path == "Anexos/grafico-cargas.png")
        #expect(resolver.resolve(Embed(markdownDestination: "grafico-cargas.png", alt: "Gráfico"), from: "Projetos/Referências.md")?.path == "Anexos/grafico-cargas.png")
        #expect(resolver.resolve(Embed(WikiLink(target: "grafico-cargas.png", isEmbed: true)), from: "")?.path == "Anexos/grafico-cargas.png")
        #expect(resolver.resolve(Embed(markdownDestination: "https://example.com/grafico-cargas.png", alt: ""), from: "") == nil)
        #expect(resolver.resolve(Embed(markdownDestination: "Anexos/faltando.png", alt: ""), from: "") == nil)
    }

    @Test func resolvesMarkdownPathsRelativeToTheNote() throws {
        let resolver = LinkResolver(tree: try VaultScanner.scan(sampleVault))
        let resolve = { (destination: String, note: String) in
            resolver.resolve(Embed(markdownDestination: destination, alt: ""), from: note)?.path
        }
        #expect(resolve("../Anexos/icone.png", "Projetos/Nota.md") == "Anexos/icone.png")
        #expect(resolve("./Anexos/icone.png", "Nota.md") == "Anexos/icone.png")
        #expect(resolve("./icone.png", "Anexos/Nota.md") == "Anexos/icone.png")
        #expect(resolve("../../Anexos/grafico%2Dcargas.png", "Projetos/Fase 1/Nota.md") == "Anexos/grafico-cargas.png")
    }

    @Test func resolvesWikiEmbedsFromTheNoteThatHoldsThem() {
        let resolver = LinkResolver(tree: vaultFiles(["Trabalho/Anexos/grafico.png", "Anexos/grafico.png", "Trabalho/Pauta.md"]))
        let embed = Embed(WikiLink(target: "grafico.png", isEmbed: true))
        #expect(resolver.resolve(embed, from: "Trabalho/Pauta.md")?.path == "Trabalho/Anexos/grafico.png")
        #expect(resolver.resolve(embed, from: "Inbox.md")?.path == "Anexos/grafico.png")
    }
}
