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
        "Rascunho [v2].md",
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

    /// Obsidian's own link writer does both.
    @Test func leavesOutTheNoteForItsOwnHeadingsAndARepeatedAlias() throws {
        let treino = try file("Áreas/Saúde/Treino.md")
        #expect(formatter(.shortest).link(to: treino, from: treino.path, subpath: "Plano") == "[[#Plano]]")
        #expect(formatter(.shortest).link(to: treino, from: treino.path) == "[[Treino]]")
        #expect(formatter(.shortest, markdown: true).link(to: treino, from: treino.path, subpath: "Semana 1") == "[Treino](#Semana%201)")
        #expect(formatter(.shortest).link(to: treino, from: "Nota.md", alias: "treino") == "[[treino]]")
        #expect(formatter(.shortest).link(to: treino, from: "Nota.md", subpath: "Plano", alias: "treino#plano") == "[[treino#plano]]")
    }

    /// `#` would start a heading, `|` an alias, and a bracket would end the link.
    @Test func writesAMarkdownLinkForANameAWikilinkCantHold() throws {
        let links = formatter(.shortest)
        #expect(links.link(to: try file("C# & F#.md"), from: "Nota.md") == "[C# & F#](C%23%20&%20F%23.md)")
        #expect(links.link(to: try file("Rascunho [v2].md"), from: "Nota.md", isEmbed: true) == "![](Rascunho%20%5Bv2%5D.md)")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: "Nota.md") == "[[Treino]]")
    }

    @Test func writesMarkdownLinksPercentEncodedWithTheExtension() throws {
        let links = formatter(.absolute, markdown: true)
        let source = "Nota.md"
        // Like Obsidian, accents and emoji stay as written.
        #expect(links.link(to: try file("💼 Trabalho/📁 Projetos/Roteiro do app.md"), from: source)
            == "[Roteiro do app](💼%20Trabalho/📁%20Projetos/Roteiro%20do%20app.md)")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: source, subpath: "Semana atual#Dia 1")
            == "[Treino](Áreas/Saúde/Treino.md#Semana%20atual#Dia%201)")
        #expect(links.link(to: try file("Áreas/Saúde/Treino.md"), from: source, subpath: "^resumo", alias: "o resumo")
            == "[o resumo](Áreas/Saúde/Treino.md#^resumo)")
        #expect(links.link(to: try file("Anexos/foto 1.png"), from: source, isEmbed: true) == "![](Anexos/foto%201.png)")
        #expect(links.link(to: try file("C# & F#.md"), from: source) == "[C# & F#](C%23%20&%20F%23.md)")
        #expect(links.link(to: try file("Notas (rascunho)/100% pronto.md"), from: source)
            == "[100% pronto](Notas%20%28rascunho%29/100%25%20pronto.md)")
        #expect(links.link(to: try file("Re: reunião.md"), from: source) == "[Re: reunião](Re%3A%20reunião.md)")
        #expect(LinkFormatter.encoded("a\u{00A0}b\u{85}c") == "a%C2%A0b%C2%85c")

        let relative = formatter(.relative, markdown: true)
        #expect(relative.link(to: try file("A/Nota.md"), from: "A/Nova.md") == "[Nota](./Nota.md)")
        #expect(relative.link(to: try file("Nota.md"), from: "A/Sub/Fundo.md") == "[Nota](../../Nota.md)")
    }

    @Test func escapesMarkdownLinkText() throws {
        let links = formatter(.shortest, markdown: true)
        let nota = try file("Nota.md")
        #expect(links.link(to: nota, from: "X.md", alias: "[rascunho]") == "[\\[rascunho\\]](Nota.md)")
        // An escaped closing bracket would leave the link open.
        #expect(links.link(to: nota, from: "X.md", alias: "pasta\\") == "[pasta\\\\](Nota.md)")
        #expect(links.link(to: nota, from: "X.md", alias: "a|b", inTable: true) == "[a\\|b](Nota.md)")
        #expect(links.link(to: nota, from: "X.md", alias: "a|b") == "[a|b](Nota.md)")
    }

    /// Each link is a whole cell in a table row, and the index still finds it there.
    @Test func keepsMarkdownLinksWholeInATable() throws {
        let links = formatter(.shortest, markdown: true)
        let nota = try file("Nota.md")
        for alias in ["a|b", "pasta\\", "[x]"] {
            let link = links.link(to: nota, from: "X.md", alias: alias, inTable: true)
            let table = "| Nome | Link |\n| --- | --- |\n| x | \(link) |\n"
            #expect(NoteMetadata(text: table).links.map(\.target) == ["Nota.md"], "\(link)")
        }
    }

    /// Every link the formatter writes, in each format and syntax, from each folder, resolves back to its file.
    @Test(arguments: AppSettings.LinkFormat.allCases, [false, true])
    func linksResolveBackToTheirFile(format: AppSettings.LinkFormat, markdown: Bool) throws {
        let resolver = LinkResolver(tree: files)
        let links = LinkFormatter(resolver: resolver, format: format, usesMarkdownLinks: markdown)
        let sources = ["Nova.md", "A/Nova.md", "A/Sub/Nova.md", "💼 Trabalho/📁 Projetos/Ata.md", "🏠 Pessoal/Nova.md", "Y/Outra/Nova.md"]
        for source in sources {
            for file in files {
                let text = links.link(to: file, from: source, subpath: "Plano#Semana 1")
                let resolved: VaultItem?
                let heading: String?
                if !text.hasPrefix("[[") {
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
