import Foundation
import Testing
@testable import VaultKit

@Suite struct UnlinkedMentionsTests {
    private func note(_ path: String) -> VaultItem {
        VaultItem(url: URL(filePath: "/v/" + path), path: path, kind: .note)
    }

    /// Each group as `path: mention, mention`.
    private func find(_ text: String, _ candidates: [UnlinkedMentions.Candidate], at path: String = "Aberta.md") -> [String] {
        UnlinkedMentions.find(in: text, at: path, candidates: candidates).map { group in
            group.note.path + ": " + group.mentions.map(\.text).joined(separator: ", ")
        }
    }

    @Test func findsWholeWordsInAnyCase() {
        let candidates = [UnlinkedMentions.Candidate(note: note("Treino.md"))]
        #expect(find("Hoje teve treino. Depois, TREINO de novo.", candidates) == ["Treino.md: treino, TREINO"])
        #expect(find("Treinos e destreino não contam.", candidates).isEmpty)
    }

    @Test func leavesOutLinksCodeTagsAndTheFrontmatter() {
        let candidates = [UnlinkedMentions.Candidate(note: note("Treino.md"))]
        let text = """
        ---
        tipo: Treino
        ---
        [[Treino]] e [o treino](Treino.md), `Treino`, #Treino.

        ```
        Treino
        ```
        Só este treino conta.
        """
        let groups = UnlinkedMentions.find(in: text, at: "Aberta.md", candidates: candidates)
        #expect(groups.map { $0.mentions.map(\.text) } == [["treino"]])
        #expect(groups.first?.mentions.first?.line == 8)
    }

    @Test func readsAliasesAndSkipsTheNoteItself() {
        let candidates = [
            UnlinkedMentions.Candidate(note: note("Bem-vindo.md"), aliases: ["Home", "Início"]),
            UnlinkedMentions.Candidate(note: note("Aberta.md")),
        ]
        #expect(find("Volte ao início pela home. Aberta não conta.", candidates) == ["Bem-vindo.md: início, home"])
    }

    @Test func letsTheLongerNameTakeTheText() {
        let candidates = [
            UnlinkedMentions.Candidate(note: note("Nota.md")),
            UnlinkedMentions.Candidate(note: note("Nota 1.md")),
        ]
        #expect(find("Ver Nota 1 e a nota.", candidates) == ["Nota.md: nota", "Nota 1.md: Nota 1"])
    }

    @Test func listsEveryNoteWithTheName() {
        let candidates = [
            UnlinkedMentions.Candidate(note: note("Trabalho/2026-10-09.md")),
            UnlinkedMentions.Candidate(note: note("Pessoal/2026-10-09.md")),
            UnlinkedMentions.Candidate(note: VaultItem(url: URL(filePath: "/v/2026-10-09.base"), path: "2026-10-09.base", kind: .base)),
        ]
        #expect(find("Como em 2026-10-09.", candidates) == ["Pessoal/2026-10-09.md: 2026-10-09", "Trabalho/2026-10-09.md: 2026-10-09"])
    }

    @Test func turnsAMentionIntoAnEdit() throws {
        let treino = note("Saúde/Treino.md")
        let resolver = LinkResolver(tree: [treino, note("Outro/Treino.md")])
        let text = "Fiz o treino hoje."
        let mention = try #require(UnlinkedMentions.find(in: text, at: "Aberta.md", candidates: [.init(note: treino)]).first?.mentions.first)
        let edit = try mention.linkingEdit(to: treino, in: text, resolver: resolver)
        #expect(edit.range == NSRange(location: 6, length: 6))
        // Another note has the name, so the link gives the path, and the text it showed stays.
        #expect(edit.replacement == "[[Saúde/Treino|treino]]")
        #expect(TextEdit.applying([edit], to: text) == "Fiz o [[Saúde/Treino|treino]] hoje.")
    }

    @Test func refusesAMentionThatMoved() throws {
        let treino = note("Treino.md")
        let mention = try #require(UnlinkedMentions.find(in: "Um treino.", at: "Aberta.md", candidates: [.init(note: treino)]).first?.mentions.first)
        #expect(throws: LinkingError.textChanged) {
            try mention.linkingEdit(to: treino, in: "Outro texto.", resolver: LinkResolver(tree: [treino]))
        }
    }
}
