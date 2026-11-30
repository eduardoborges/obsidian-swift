import Testing
@testable import VaultKit

@Suite struct RecentFilesTests {
    @Test func keepsTheNewestFirstOnce() {
        var recent = RecentFiles()
        recent.add("Bem-vindo.md")
        recent.add("Leituras.base")
        recent.add("Bem-vindo.md")
        #expect(recent.paths == ["Bem-vindo.md", "Leituras.base"])
    }

    @Test func dropsTheOldestPastTheLimit() {
        var recent = RecentFiles(paths: (1...12).map { "\($0).md" })
        #expect(recent.paths.count == RecentFiles.limit)
        #expect(recent.paths.first == "1.md")

        recent.add("Novo.md")
        #expect(recent.paths.count == RecentFiles.limit)
        #expect(recent.paths.first == "Novo.md")
        #expect(!recent.paths.contains("10.md"))
    }

    @Test func keepsAMovedFileUnderItsNewPath() {
        var recent = RecentFiles(paths: ["Áreas/Saúde/Treino.md", "Bem-vindo.md"])
        recent.follow(FileMove(source: "Áreas/Saúde/Treino.md", destination: "Áreas/Saúde/Força.md"))
        #expect(recent.paths == ["Áreas/Saúde/Força.md", "Bem-vindo.md"])
    }
}
