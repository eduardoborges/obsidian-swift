import Foundation
import Testing
@testable import VaultKit

@Suite struct LinkFormatterTests {
    let files = vaultFiles([
        "💼 Trabalho/📓 Diario/2026-10-09.md",
        "💼 Trabalho/📁 Projetos/Ata.md",
        "💼 Trabalho/📁 Projetos/Roteiro do app.md",
        "🏠 Pessoal/📓 Diario/2026-10-09.md",
        "Áreas/Saúde/Treino.md",
        "Nota.md",
        "A/Nota.md",
        "A/Sub/Fundo.md",
        "X/Sub/Ideia.md",
        "Y/Outra/Ideia.md",
        "Anexos/foto 1.png",
        "Leituras.base",
        "C# & F#.md",
        "Notas (rascunho)/100% pronto.md",
        "Re: reunião.md",
    ])

    private func formatter(_ format: AppSettings.LinkFormat, markdown: Bool = false) -> LinkFormatter {
        LinkFormatter(resolver: LinkResolver(tree: files), format: format, usesMarkdownLinks: markdown)
    }

    private func file(_ path: String) throws -> VaultItem {
        try #require(files.first { $0.path == path })
    }

    @Test func writesTheNameOrElseTheVaultPath() throws {
        let links = formatter(.shortest)
        let source = "💼 Trabalho/📁 Projetos/Ata.md"
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: source) == "[[Treino]]")
        #expect(links.link(to: try file("💼 Trabalho/📓 Diario/2026-10-09.md"), from: source) == "[[💼 Trabalho/📓 Diario/2026-10-09]]")
        #expect(links.link(to: try file("X/Sub/Ideia.md"), from: source) == "[[X/Sub/Ideia]]")
        #expect(links.link(to: try file("A/Nota.md"), from: source) == "[[A/Nota]]")
        #expect(links.link(to: try file("Nota.md"), from: "A/Sub/Fundo.md") == "[[Nota]]")
        #expect(links.link(to: try file("Anexos/foto 1.png"), from: source, isEmbed: true) == "![[foto 1.png]]")
        #expect(links.link(to: try file("Leituras.base"), from: source) == "[[Leituras.base]]")
    }

    @Test func writesThePathFromTheSourceFolder() throws {
        let links = formatter(.relative)
        #expect(links.link(to: try file("💼 Trabalho/📓 Diario/2026-10-09.md"), from: "💼 Trabalho/📁 Projetos/Ata.md")
            == "[[../📓 Diario/2026-10-09]]")
        #expect(links.link(to: try file("💼 Trabalho/📁 Projetos/Roteiro do app.md"), from: "💼 Trabalho/📁 Projetos/Ata.md")
            == "[[Roteiro do app]]")
        #expect(links.link(to: try file("A/Sub/Fundo.md"), from: "A/Nova.md") == "[[./Sub/Fundo]]")
        #expect(links.link(to: try file("Nota.md"), from: "A/Sub/Fundo.md") == "[[../../Nota]]")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: "Nova.md") == "[[Áreas/Saúde/Treino]]")
        // From A, `Nota` alone would mean the Nota.md in the vault folder.
        #expect(links.link(to: try file("A/Nota.md"), from: "A/Nova.md") == "[[./Nota]]")
        #expect(links.link(to: try file("💼 Trabalho/📓 Diario/2026-10-09.md"), from: "💼 Trabalho/📓 Diario/2026-10-10.md")
            == "[[./2026-10-09]]")
    }

    @Test func writesTheVaultPath() throws {
        let links = formatter(.absolute)
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: "Nota.md") == "[[Áreas/Saúde/Treino]]")
        #expect(links.link(to: try file("Nota.md"), from: "A/Nota.md") == "[[Nota]]")
        #expect(links.link(to: try file("Anexos/foto 1.png"), from: "Nota.md") == "[[Anexos/foto 1.png]]")
    }

    @Test func addsTheSubpathAliasAndEmbed() throws {
        let links = formatter(.shortest)
        let treino = try file("Áreas/Saúde/Treino.md")
        #expect(links.link(to: treino, from: "Nota.md", subpath: "Semana atual") == "[[Treino#Semana atual]]")
        #expect(links.link(to: treino, from: "Nota.md", subpath: "Plano#Semana 1", alias: "semana") == "[[Treino#Plano#Semana 1|semana]]")
        #expect(links.link(to: treino, from: "Nota.md", subpath: "^resumo", isEmbed: true) == "![[Treino#^resumo]]")
        #expect(links.link(to: treino, from: "Nota.md", alias: "academia", inTable: true) == "[[Treino\\|academia]]")
        #expect(links.link(to: treino, from: "Nota.md", subpath: "") == "[[Treino]]")
    }

    @Test func writesMarkdownLinksPercentEncodedWithTheExtension() throws {
        let links = formatter(.absolute, markdown: true)
        let source = "Nota.md"
        #expect(links.link(to: try file("💼 Trabalho/📁 Projetos/Roteiro do app.md"), from: source)
            == "[Roteiro do app](%F0%9F%92%BC%20Trabalho/%F0%9F%93%81%20Projetos/Roteiro%20do%20app.md)")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: source, subpath: "Semana atual#Dia 1")
            == "[Treino](%C3%81reas/Sa%C3%BAde/Treino.md#Semana%20atual#Dia%201)")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: source, subpath: "^resumo", alias: "o resumo")
            == "[o resumo](%C3%81reas/Sa%C3%BAde/Treino.md#^resumo)")
        #expect(links.link(to: try file("Anexos/foto 1.png"), from: source, isEmbed: true) == "![](Anexos/foto%201.png)")
        #expect(links.link(to: try file("C# & F#.md"), from: source) == "[C# & F#](C%23%20&%20F%23.md)")
        #expect(links.link(to: try file("Notas (rascunho)/100% pronto.md"), from: source)
            == "[100% pronto](Notas%20%28rascunho%29/100%25%20pronto.md)")
        #expect(links.link(to: try file("Re: reunião.md"), from: source) == "[Re: reunião](Re%3A%20reuni%C3%A3o.md)")

        let relative = formatter(.relative, markdown: true)
        #expect(relative.link(to: try file("A/Nota.md"), from: "A/Nova.md") == "[Nota](./Nota.md)")
        #expect(relative.link(to: try file("Nota.md"), from: "A/Sub/Fundo.md") == "[Nota](../../Nota.md)")
    }

    @Test func escapesBracketsInMarkdownLinkText() throws {
        let links = formatter(.shortest, markdown: true)
        #expect(links.link(to: try file("Nota.md"), from: "Nota.md", alias: "[rascunho]") == "[\\[rascunho\\]](Nota.md)")
    }

    /// Every link the formatter writes, in each format and syntax, from each folder, resolves back to its file.
    @Test(arguments: AppSettings.LinkFormat.allCases, [false, true])
    func linksResolveBackToTheirFile(format: AppSettings.LinkFormat, markdown: Bool) throws {
        let resolver = LinkResolver(tree: files)
        let links = LinkFormatter(resolver: resolver, format: format, usesMarkdownLinks: markdown)
        let sources = ["Nova.md", "A/Nova.md", "A/Sub/Nova.md", "💼 Trabalho/📁 Projetos/Ata.md", "🏠 Pessoal/Nova.md", "Y/Outra/Nova.md"]
        let reserved: Set<Character> = ["#", "|", "^", "[", "]"]

        for source in sources {
            for file in files {
                // A wikilink can't hold these, in Obsidian either.
                if !markdown, file.path.contains(where: reserved.contains) { continue }
                let text = links.link(to: file, from: source, subpath: "Plano#Semana 1")
                let resolved: VaultItem?
                let heading: String?
                if markdown {
                    let match = try #require(text.wholeMatch(of: /!?\[(?:\\.|[^\]])*\]\((?<destination>[^)]*)\)/))
                    let destination = String(match.output.destination)
                    resolved = resolver.resolve(markdownPath: destination, from: source)
                    heading = MarkdownLinkDestination(destination)?.heading
                } else {
                    let match = try #require(InlineScanner.matches(in: text).first)
                    guard case .wikiLink(let link) = match.kind else { Issue.record("\(text) isn't a wikilink"); continue }
                    resolved = resolver.resolve(link, from: source)
                    heading = link.heading
                }
                #expect(resolved?.path == file.path, "\(text) from \(source)")
                #expect(heading == "Plano#Semana 1", "\(text)")
            }
        }
    }
}
