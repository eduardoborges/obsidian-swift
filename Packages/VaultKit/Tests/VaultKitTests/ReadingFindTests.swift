import Foundation
import Testing
@testable import VaultKit

struct ReadingFindTests {
    private func marked(_ note: String, _ query: String, current: Int? = nil, renderedLanguages: Set<String> = []) -> (blocks: [Block], matches: [ReadingFind.Match]) {
        let (blocks, _) = ReadingModel.blocksWithLines(for: note)
        let found = ReadingFind.mark(blocks, query: query, current: current, renderedLanguages: renderedLanguages)
        return (found.blocks, found.matches)
    }

    /// The marked pieces of the runs, as `text:mark`.
    private func pieces(_ runs: [InlineRun]) -> [String] {
        runs.compactMap { run in run.findMark.map { "\(run.text):\($0)" } }
    }

    @Test func ignoresCaseButNotAccentsAndNeverOverlaps() {
        #expect(ReadingFind.ranges(of: "ola", in: "Olá, ola e OLA") == [NSRange(location: 5, length: 3), NSRange(location: 11, length: 3)])
        #expect(ReadingFind.ranges(of: "aa", in: "aaaaa").count == 2)
        #expect(ReadingFind.ranges(of: "", in: "texto").isEmpty)
    }

    @Test func matchesOnlyWhatLowercasesToTheQuery() {
        #expect(ReadingFind.ranges(of: "strasse", in: "Straße, strasse e STRASSE") == [NSRange(location: 8, length: 7), NSRange(location: 18, length: 7)])
        #expect(ReadingFind.ranges(of: "straße", in: "STRASSE").isEmpty)
        #expect(ReadingFind.ranges(of: "STRAßE", in: "na straße") == [NSRange(location: 3, length: 6)])
        // An accent written as its own character isn't the same text.
        #expect(ReadingFind.ranges(of: "olá", in: "ola\u{301} e olá") == [NSRange(location: 7, length: 3)])
    }

    @Test func findsTheTextTheNoteShowsAcrossFormatting() {
        let (blocks, matches) = marked("Um **ne**gócio e [[Destino|um apelido]].", "negócio")
        #expect(matches.count == 1)
        guard case .paragraph(let runs) = blocks.first else {
            Issue.record("no paragraph: \(blocks)")
            return
        }
        #expect(pieces(runs) == ["ne:match", "gócio:match"])
        // The bold piece keeps its style.
        #expect(runs.first { $0.text == "ne" }?.style == .bold)
        #expect(marked("Um **ne**gócio e [[Destino|um apelido]].", "apelido").matches.count == 1)
        #expect(marked("Um **ne**gócio e [[Destino|um apelido]].", "Destino").matches.isEmpty)
        #expect(marked("Um **ne**gócio.", "**").matches.isEmpty)
    }

    @Test func aMatchStaysInsideItsBlock() {
        #expect(marked("abc\n\ndef", "cd").matches.isEmpty)
        #expect(marked("abc\n\ndef", "c").matches.count == 1)
    }

    @Test func marksTheCurrentMatchApart() {
        let (blocks, matches) = marked("um gato\n\noutro gato e mais um gato", "gato", current: 1)
        #expect(matches.map(\.block) == [0, 1, 1])
        guard case .paragraph(let runs) = blocks.last else {
            Issue.record("no paragraph: \(blocks)")
            return
        }
        #expect(pieces(runs) == ["gato:current", "gato:match"])
        #expect(runs.map(\.text).joined() == "outro gato e mais um gato")
        #expect(blocks.holdsCurrentFindMatch)
        #expect(!marked("um gato", "gato").blocks.holdsCurrentFindMatch)
    }

    @Test func leavesTheBlocksAloneWithoutAQuery() {
        let (blocks, _) = ReadingModel.blocksWithLines(for: "# Título\ntexto")
        let found = ReadingFind.mark(blocks, query: "", current: 0)
        #expect(found.blocks == blocks)
        #expect(found.matches.isEmpty)
    }

    @Test func knowsTheFoldsThatHideAMatch() {
        let note = """
            # Semana
            - Segunda
              - Corrida
              - Ler
            - Terça

            > [!tip]- Dica
            > Ler devagar

            > [!note] Fixo
            > Ler sempre
            """
        let (_, matches) = marked(note, "ler")
        // The nested item hides under Segunda, on line 1. The folding callout starts on line 6, the other doesn't fold.
        #expect(matches == [
            .init(block: 1, folds: [1]),
            .init(block: 2, folds: [6]),
            .init(block: 3, folds: []),
        ])
        // An item's first line shows while it's folded.
        #expect(marked(note, "segunda").matches.map(\.folds) == [[]])
    }

    @Test func aCalloutWithNoTitleMatchesItsType() {
        let (blocks, matches) = marked("> [!warning]\n> texto", "warn")
        #expect(matches.count == 1)
        guard case .callout(let callout) = blocks.first else {
            Issue.record("no callout: \(blocks)")
            return
        }
        #expect(pieces(callout.title) == ["Warn:match"])
        // Without a match the title stays empty, so the callout shows as it did.
        guard case .callout(let unmatched) = marked("> [!warning]\n> texto", "texto").blocks.first else {
            Issue.record("no callout")
            return
        }
        #expect(unmatched.title.isEmpty)
    }

    @Test func codeAndHTMLKeepTheirTextAndGetRanges() {
        let note = "```swift\nlet valor = 1\nlet outro = 2\n```\n\n<script>\nvalor\n</script>\n\n```base\nviews: valor\n```"
        let (blocks, matches) = marked(note, "VALOR", current: 0, renderedLanguages: ["base"])
        #expect(matches.count == 2)
        guard case .found(.code(_, let code), let ranges) = blocks.first else {
            Issue.record("no code: \(blocks)")
            return
        }
        #expect(code == "let valor = 1\nlet outro = 2")
        #expect(ranges == [FindRange(range: NSRange(location: 4, length: 5), mark: .current)])
        guard case .found(.html, let htmlRanges) = blocks[1] else {
            Issue.record("no html: \(blocks)")
            return
        }
        #expect(htmlRanges.map(\.mark) == [.match])
        // The base shows a table, not its YAML.
        guard case .code = blocks[2] else {
            Issue.record("the base's code was marked: \(blocks[2])")
            return
        }
    }

    @Test func searchesTablesFootnotesAndDetails() {
        let note = """
            | Livro | Autor |
            | --- | --- |
            | Duna | Herbert |

            Texto com nota[^1].

            <details>
            <summary>Mais</summary>
            Duna de novo
            </details>

            [^1]: Duna na nota.
            """
        let (blocks, matches) = marked(note, "duna")
        #expect(matches.count == 3)
        guard case .table(let table) = blocks.first else {
            Issue.record("no table: \(blocks)")
            return
        }
        #expect(pieces(table.rows[0][0]) == ["Duna:match"])
        guard case .footnotes(let footnotes) = blocks.last else {
            Issue.record("no footnotes: \(blocks)")
            return
        }
        #expect(footnotes.first?.blocks.holdsCurrentFindMatch == false)
        #expect(marked(note, "duna", current: 2).blocks.last?.holdsCurrentFindMatch == true)
        // A closed `<details>` opens when its blocks hold the current match.
        let details = marked(note, "duna", current: 1).blocks.compactMap { block -> [Block]? in
            if case .details(_, let inner, false) = block { inner } else { nil }
        }
        #expect(details.count == 1)
        #expect(details.first?.holdsCurrentFindMatch == true)
    }

    /// Embeds of `Outra` and `Terceira`, whose notes are `notes`, as the app reads them from the vault.
    private func embeddedNotes(_ notes: [String: String]) -> ReadingFind.EmbeddedNotes {
        { embed, _ in
            guard case .wiki(let link) = embed.source, let text = notes[link.target] else { return nil }
            return ReadingFind.EmbeddedNote(path: "\(link.target).md", subpath: nil, title: link.target, blocks: ReadingModel.blocks(for: text))
        }
    }

    @Test func searchesTheNotesItEmbedsWhereTheyShow() {
        let note = "Primeiro alvo fora.\n\n![[Outra]]\n\nÚltimo alvo fora."
        let embeds = embeddedNotes(["Outra": "Texto embutido com alvo dentro."])
        let (blocks, _) = ReadingModel.blocksWithLines(for: note)
        let found = ReadingFind.mark(blocks, query: "alvo", current: 1, notePath: "Nota.md", embeddedNotes: embeds)
        #expect(found.matches.map(\.block) == [0, 1, 2])
        guard case .foundInEmbed(_, let title, let inner) = found.blocks[1], case .paragraph(let runs) = inner.first else {
            Issue.record("no embed with matches: \(found.blocks[1])")
            return
        }
        #expect(title.isEmpty)
        #expect(pieces(runs) == ["alvo:current"])
        #expect(found.blocks[1].holdsCurrentFindMatch)
        // The header names the note.
        let named = ReadingFind.mark(blocks, query: "outra", current: nil, notePath: "Nota.md", embeddedNotes: embeds)
        guard case .foundInEmbed(_, let ranges, _) = named.blocks[1] else {
            Issue.record("the title wasn't searched: \(named.blocks[1])")
            return
        }
        #expect(ranges == [FindRange(range: NSRange(location: 0, length: 5), mark: .match)])
        // Without matches inside, the embed stays as it was.
        guard case .embed = ReadingFind.mark(blocks, query: "último", current: nil, notePath: "Nota.md", embeddedNotes: embeds).blocks[1] else {
            Issue.record("an embed without matches changed")
            return
        }
    }

    @Test func searchesNestedEmbedsButNotOneThatLoops() {
        let embeds = embeddedNotes(["Outra": "Fora alvo\n\n![[Terceira]]", "Terceira": "Dentro alvo\n\n![[Outra]]"])
        let (blocks, _) = ReadingModel.blocksWithLines(for: "![[Outra]]")
        // Outra shows Terceira, whose embed of Outra is a loop that shows nothing.
        #expect(ReadingFind.mark(blocks, query: "alvo", current: nil, notePath: "Nota.md", embeddedNotes: embeds).matches.count == 2)
        // A note that embeds itself shows a message instead.
        let (own, _) = ReadingModel.blocksWithLines(for: "![[Outra]]")
        #expect(ReadingFind.mark(own, query: "alvo", current: nil, notePath: "Outra.md", embeddedNotes: embeds).matches.isEmpty)
    }

    @Test func anEmbeddedNoteFoldsOnlyWithTheNoteAroundIt() {
        let note = "- Item\n  ![[Outra]]"
        let embeds = embeddedNotes(["Outra": "- Lista alvo\n  - Filho alvo\n\n> [!tip]- Dica\n> alvo"])
        let (blocks, _) = ReadingModel.blocksWithLines(for: note)
        let found = ReadingFind.mark(blocks, query: "alvo", current: nil, notePath: "Nota.md", embeddedNotes: embeds)
        // Each match is under the item on line 0, and nothing in the embedded note folds.
        #expect(found.matches == Array(repeating: .init(block: 0, folds: [0]), count: 3))
    }

    @Test func searchesThePropertiesBeforeTheNote() {
        let (blocks, _) = ReadingModel.blocksWithLines(for: "Primeiro alvo fora.")
        let properties = [
            ReadingFind.ShownProperty(key: "tag", texts: ["alvo na propriedade"]),
            ReadingFind.ShownProperty(key: "nada", texts: ["outra coisa"]),
            ReadingFind.ShownProperty(key: "lista", texts: ["um", "alvo e alvo"]),
        ]
        let found = ReadingFind.mark(blocks, query: "alvo", current: 0, properties: properties)
        #expect(found.matches.map(\.block) == [nil, nil, nil, 0])
        #expect(found.properties["tag"] == [[FindRange(range: NSRange(location: 0, length: 4), mark: .current)]])
        #expect(found.properties["nada"] == nil)
        #expect(found.properties["lista"]?.map(\.count) == [0, 2])
    }

    @Test func aPropertyShowsTheTextOfItsValue() {
        #expect(PropertyField.text("Texto").shownTexts == ["Texto"])
        #expect(PropertyField.text("[[Livro#Parte|Apelido]]").shownTexts == ["Apelido"])
        #expect(PropertyField.text("[[Livro#Parte]]").shownTexts == ["Livro › Parte"])
        #expect(PropertyField.list([.string("um"), .string("[[Dois]]")]).shownTexts == ["um", "Dois"])
        #expect(PropertyField.tags(["ideia", "#feito"]).shownTexts == ["#ideia", "#feito"])
        #expect(PropertyField.mismatch("abc").shownTexts == ["abc"])
        // Obsidian's number, date and checkbox fields are inputs, which its find bar doesn't read.
        #expect(PropertyField.number(3).shownTexts.isEmpty)
        #expect(PropertyField.checkbox(true).shownTexts.isEmpty)
        #expect(PropertyField.date(Date()).shownTexts.isEmpty)
    }

    @Test func embedsAndFormulasHaveNoTextToFind() {
        #expect(marked("![[foto.png]]\n\nTexto $foto$ e ![[foto.png]] aqui", "foto").matches.isEmpty)
        // A match can run across a formula, which shows no text.
        #expect(marked("ab$x$cd", "abcd").matches.count == 1)
    }
}
