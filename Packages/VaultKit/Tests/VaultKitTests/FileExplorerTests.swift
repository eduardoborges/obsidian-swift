import Foundation
import Testing
@testable import VaultKit

@Suite struct FileExplorerTests {
    private func file(_ path: String) -> VaultItem {
        let kind: VaultItem.Kind = path.hasSuffix(".md") ? .note : .attachment
        return VaultItem(url: URL(filePath: "/Cofre/\(path)"), path: path, kind: kind, children: nil)
    }

    private func folder(_ path: String, _ children: [VaultItem]) -> VaultItem {
        VaultItem(url: URL(filePath: "/Cofre/\(path)", directoryHint: .isDirectory), path: path, kind: .folder, children: children)
    }

    private func day(_ number: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(number) * 86_400)
    }

    /// Folders `Arquivo` and `Projetos`, then `nota 2`, `Nota 10` and `Ária`, made and changed on different days.
    private var tree: [VaultItem] {
        [
            folder("Arquivo", [file("Arquivo/velha.md")]),
            folder("Projetos", [file("Projetos/b.md"), file("Projetos/a.md")]),
            file("nota 2.md"), file("Nota 10.md"), file("Ária.md"),
        ]
    }

    private var dates: [String: FileDates] {
        [
            "nota 2.md": FileDates(created: day(1), modified: day(5)),
            "Nota 10.md": FileDates(created: day(3), modified: day(4)),
            "Ária.md": FileDates(created: day(2), modified: day(6)),
            "Projetos/a.md": FileDates(created: day(1), modified: day(1)),
            "Projetos/b.md": FileDates(created: day(1), modified: day(1)),
        ]
    }

    private func paths(_ order: ExplorerSortOrder) -> [String] {
        FileExplorer.sorted(tree, by: order, dates: dates).map(\.path)
    }

    @Test func sortsByNameInFinderOrder() {
        // Numbers count as numbers, and accents and case don't decide the order.
        #expect(paths(.alphabetical) == ["Arquivo", "Projetos", "Ária.md", "nota 2.md", "Nota 10.md"])
        #expect(paths(.alphabeticalReverse) == ["Projetos", "Arquivo", "Nota 10.md", "nota 2.md", "Ária.md"])
    }

    @Test func sortsByModifiedTime() {
        #expect(paths(.byModifiedTime) == ["Arquivo", "Projetos", "Ária.md", "nota 2.md", "Nota 10.md"])
        #expect(paths(.byModifiedTimeReverse) == ["Arquivo", "Projetos", "Nota 10.md", "nota 2.md", "Ária.md"])
    }

    @Test func sortsByCreatedTime() {
        #expect(paths(.byCreatedTime) == ["Arquivo", "Projetos", "Nota 10.md", "Ária.md", "nota 2.md"])
        #expect(paths(.byCreatedTimeReverse) == ["Arquivo", "Projetos", "nota 2.md", "Ária.md", "Nota 10.md"])
    }

    @Test func sortsInsideFoldersAndBreaksTiesByName() throws {
        let sorted = FileExplorer.sorted(tree, by: .byModifiedTime, dates: dates)
        let projects = try #require(sorted.item(atPath: "Projetos")?.children)
        #expect(projects.map(\.path) == ["Projetos/a.md", "Projetos/b.md"])
    }

    @Test func putsFilesWithoutDatesLast() {
        let sorted = FileExplorer.sorted([file("sem data.md"), file("Ária.md")], by: .byModifiedTime, dates: dates)
        #expect(sorted.map(\.path) == ["Ária.md", "sem data.md"])
        let oldestFirst = FileExplorer.sorted([file("Ária.md"), file("sem data.md")], by: .byModifiedTimeReverse, dates: dates)
        #expect(oldestFirst.map(\.path) == ["sem data.md", "Ária.md"])
    }

    @Test func filtersByNameKeepingTheFoldersAround() {
        let filtered = FileExplorer.filtered(tree, matching: "A.MD")
        #expect(filtered.map(\.path) == ["Arquivo", "Projetos", "Ária.md"])
        #expect(filtered.item(atPath: "Projetos")?.children?.map(\.path) == ["Projetos/a.md"])
    }

    @Test func filterIgnoresAccentsAndCase() {
        #expect(FileExplorer.filtered(tree, matching: "aria").map(\.path) == ["Ária.md"])
        #expect(FileExplorer.filtered(tree, matching: "VELHA").map(\.path) == ["Arquivo"])
        #expect(FileExplorer.filtered([file("Diário/Hoje.md")], matching: "diario").isEmpty)
    }

    @Test func aFolderThatMatchesKeepsItsFiles() {
        let filtered = FileExplorer.filtered(tree, matching: "proj")
        #expect(filtered.item(atPath: "Projetos")?.children?.count == 2)
    }

    @Test func emptyFilterKeepsEverythingAndNoMatchKeepsNothing() {
        #expect(FileExplorer.filtered(tree, matching: "  ") == tree)
        #expect(FileExplorer.filtered(tree, matching: "zzz").isEmpty)
    }

    @Test func readsDatesFromTheIndex() async throws {
        let index = VaultIndex()
        let files = try VaultScanner.scan(sampleVault).allFiles
        await index.update(files: files)
        let dates = await index.fileDates
        #expect(dates.count == files.count)
        let attributes = try sampleVault.appending(path: "Bem-vindo.md").resourceValues(forKeys: [.contentModificationDateKey])
        #expect(dates["Bem-vindo.md"]?.modified == attributes.contentModificationDate)
    }
}
