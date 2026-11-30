import Foundation
import Testing
@testable import VaultKit

/// Obsidian's Excluded files stay findable in the quick switcher and search, after everything else.
@Suite struct ExcludedRankingTests {
    private func file(_ path: String) -> VaultItem {
        VaultItem(url: URL(filePath: "/vault/\(path)"), path: path, kind: .note, children: nil)
    }

    private let excluded = ExcludedFiles(["Arquivo/"])

    private func paths(_ rows: [QuickOpenRow]) -> [String] {
        rows.compactMap { row in
            guard case .file(let file) = row else { return nil }
            return file.item.path + (file.isExcluded ? " (excluded)" : "")
        }
    }

    @Test func quickSwitcherListsExcludedFilesLast() {
        let catalog = QuickOpenCatalog(
            files: ["Arquivo/Treino.md", "Treino antigo.md", "Arquivo/Zebra.md", "Bem-vindo.md"].map(file),
            excluded: excluded
        )
        // An exact match in an excluded file still comes after a weaker match elsewhere.
        #expect(paths(catalog.rows(for: "treino", recent: [], limit: 10)) == ["Treino antigo.md", "Arquivo/Treino.md (excluded)"])
        // Recent files come first, unless they're excluded.
        #expect(paths(catalog.rows(for: "", recent: ["Arquivo/Zebra.md", "Bem-vindo.md"], limit: 10)) == [
            "Bem-vindo.md", "Treino antigo.md", "Arquivo/Zebra.md (excluded)", "Arquivo/Treino.md (excluded)",
        ])
    }

    @Test func keepsAnExcludedFileTheQueryNamesInFullPastTheLimit() {
        let others = (1...5).map { file("Treino \($0).md") }
        let catalog = QuickOpenCatalog(files: others + [file("Arquivo/Treino.md"), file("Arquivo/Treino velho.md")], excluded: excluded)
        let rows = paths(catalog.rows(for: "treino", recent: [], limit: 3))
        // Only the excluded file named in full comes back, after the three that fit.
        #expect(rows.count == 4)
        #expect(rows.last == "Arquivo/Treino.md (excluded)")
        #expect(!catalog.rows(for: "treino", recent: [], limit: 3).contains { if case .create = $0 { true } else { false } })
    }

    @Test func searchMovesExcludedFilesToTheEndOfEachSection() {
        func result(_ path: String) -> SearchResult {
            SearchResult(item: file(path), lines: [], lineCount: 0, matchCount: 1)
        }
        let results = SearchResults(
            nameMatches: [result("Arquivo/A.md"), result("B.md"), result("C.md")],
            contentMatches: [result("Arquivo/D.md"), result("Arquivo/E.md"), result("F.md")]
        )
        let ranked = results.rankingLast(excluded)
        #expect(ranked.nameMatches.map(\.item.path) == ["B.md", "C.md", "Arquivo/A.md"])
        #expect(ranked.contentMatches.map(\.item.path) == ["F.md", "Arquivo/D.md", "Arquivo/E.md"])
        #expect(results.rankingLast(ExcludedFiles([])) == results)
    }
}
