import Testing
@testable import VaultKit

@Suite struct FuzzyMatchTests {
    private func score(_ query: String, _ text: String) -> Int? {
        FuzzyMatch(query, in: text)?.score
    }

    @Test func needsTheQueryLettersInOrder() {
        #expect(FuzzyMatch("rda", in: "Roteiro do app") != nil)
        #expect(FuzzyMatch("adr", in: "Roteiro do app") == nil)
        #expect(FuzzyMatch("roteiros", in: "Roteiro") == nil)
        #expect(FuzzyMatch("", in: "Roteiro") == nil)
        #expect(FuzzyMatch("   ", in: "Roteiro") == nil)
        #expect(FuzzyMatch("a", in: "") == nil)
    }

    @Test func ignoresCaseAccentsAndSpacesInTheQuery() {
        #expect(FuzzyMatch("SAUDE", in: "Saúde") != nil)
        #expect(FuzzyMatch("diario", in: "Diário") != nil)
        #expect(FuzzyMatch("rot app", in: "Roteiro do app") != nil)
        #expect(FuzzyMatch("rotapp", in: "Roteiro do app") == FuzzyMatch("rot app", in: "Roteiro do app"))
        // Decomposed, as macOS can store file names.
        #expect(FuzzyMatch("area", in: "A\u{301}reas") != nil)
    }

    @Test func reportsWhichCharactersMatched() {
        #expect(FuzzyMatch("rda", in: "Roteiro do app")?.positions == [0, 8, 11])
        // Emoji take one position each, so the offsets line up with the name's characters.
        #expect(FuzzyMatch("pe", in: "🏠 Pessoal")?.positions == [2, 3])
    }

    @Test func prefersConsecutiveLetters() {
        #expect(score("rot", "Roteiro")! > score("rot", "Resumo de outubro tarefas")!)
        #expect(score("app", "app ideas")! > score("app", "a pretty plan")!)
    }

    @Test func prefersTheStartOfWords() {
        #expect(score("do", "Roteiro do app")! > score("do", "Redondo")!)
        #expect(score("ta", "Lista de tarefas")! > score("ta", "Lista")!)
        #expect(score("np", "newProject")! > score("np", "unprepared")!)
    }

    @Test func findsTheBestPlaceForTheLetters() {
        // Taking the first `a` it meets would land in `Diária` instead of at the start of `app`.
        #expect(FuzzyMatch("app", in: "Diária app")?.positions == [7, 8, 9])
        // The start of the word beats the earlier letter in the middle of one.
        #expect(FuzzyMatch("t", in: "Lista de tarefas")?.positions == [9])
    }

    @Test func costsLittleForLettersSkippedBeforeTheMatch() {
        // Only the letters between matches cost, so a long folder in front doesn't sink a name match.
        #expect(score("rot", "Projetos/Roteiro") == score("rot", "P/Roteiro"))
    }
}
