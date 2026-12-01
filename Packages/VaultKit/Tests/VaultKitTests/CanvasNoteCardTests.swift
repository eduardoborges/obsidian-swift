import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasNoteCardTests {
    private func note(_ path: String) throws -> String {
        try NoteStore.load(sampleVault.appending(path: path)).text
    }

    @Test func aHeadingCardShowsOnlyThatSection() throws {
        // `Mapa do app.canvas` narrows a card to Fase 1, which ends where Fase 2 starts.
        let card = CanvasNoteCard(note: try note("Projetos/Roteiro do app.md"), subpath: "#Fase 1")
        guard case .blocks(let blocks) = card, blocks.count == 2, case .list(let list) = blocks[1] else {
            Issue.record("Fase 1 is its heading and the list under it, not \(card)")
            return
        }
        #expect(blocks[0] == .heading(level: 2, runs: [InlineRun(text: "Fase 1")]))
        #expect(list.items.count == 3)
    }

    @Test func aBlockCardShowsOnlyThatBlock() throws {
        // `Painel de anexos.canvas` narrows a card to the quote above `^citacao`.
        let card = CanvasNoteCard(note: try note("Projetos/Referências.md"), subpath: "#^citacao")
        #expect(card == .blocks([.quote([.paragraph([InlineRun(text: "Uma citação para guardar.")])])]))
    }

    @Test func aHeadingPathShowsTheHeadingUnderTheOneBeforeIt() throws {
        let card = CanvasNoteCard(note: try note("Plano de estudos.md"), subpath: "#Fase 1#Semana 2")
        #expect(card == .blocks([
            .heading(level: 3, runs: [InlineRun(text: "Semana 2")]),
            .paragraph([InlineRun(text: "Prova curta na sexta.")]),
        ]))
    }

    @Test func aHeadingOrBlockTheNoteDoesntHaveIsMissing() throws {
        let plan = try note("Plano de estudos.md")
        #expect(CanvasNoteCard(note: plan, subpath: "#Fase 9") == .missing(.headings(["Fase 9"])))
        #expect(CanvasNoteCard(note: plan, subpath: "#^sumiu") == .missing(.block("sumiu")))
    }

    @Test func noSubpathOrOneThatNamesNothingShowsTheWholeNote() throws {
        let text = try note("Projetos/Roteiro do app.md")
        let whole = CanvasNoteCard.blocks(ReadingModel.blocks(for: text))
        #expect(CanvasNoteCard(note: text, subpath: nil) == whole)
        #expect(CanvasNoteCard(note: text, subpath: "") == whole)
        #expect(CanvasNoteCard(note: text, subpath: "#") == whole)
    }

    @Test func followsStrictLineBreaks() {
        let text = "## Lista\nUma linha\noutra linha\n"
        let strict = CanvasNoteCard(note: text, subpath: "#Lista", strictLineBreaks: true)
        #expect(strict == .blocks(ReadingModel.blocks(for: "## Lista\nUma linha\noutra linha", strictLineBreaks: true)))
        #expect(strict != CanvasNoteCard(note: text, subpath: "#Lista"))
    }
}
