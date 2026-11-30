import Foundation
import Testing
@testable import VaultKit

@Suite struct SearchInFolderTests {
    private func search(_ folder: String, in files: [String]) async throws -> [String] {
        let vault = FileManager.default.temporaryDirectory.appending(path: "SearchInFolder-\(UUID().uuidString)")
        for file in files {
            let url = vault.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("texto".utf8).write(to: url)
        }
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(vault).allFiles)
        let results = try await index.search(SearchQuery(parsing: SearchQuery.folderTerm(folder)))
        return (results.nameMatches + results.contentMatches).map(\.item.path).sorted()
    }

    @Test func findsTheFilesInsideTheFolderOnly() async throws {
        let files = ["Leituras/Duna.md", "Leituras/2026/Sapiens.md", "Minhas Leituras/Outra.md", "Leituras.md", "Leituras.base"]
        #expect(try await search("Leituras", in: files) == ["Leituras/2026/Sapiens.md", "Leituras/Duna.md"])
    }

    @Test func readsFolderNamesWithSymbolsAsWritten() async throws {
        let folder = "🏠 Pessoal/Diz \"oi\" (v1.2) [a+b]"
        let files = ["\(folder)/Nota.md", "🏠 Pessoal/Diz \"oi\" (v1x2) [a+b]/Outra.md", "🏠 Pessoal/Fora.md"]
        #expect(try await search(folder, in: files) == ["\(folder)/Nota.md"])
        #expect(try await search("🏠 Pessoal", in: files).count == 3)
    }

    @Test func typesAPathTerm() {
        #expect(SearchQuery.folderTerm("Áreas/Saúde") == #"path:/^Áreas\/Saúde\//"#)
    }
}
