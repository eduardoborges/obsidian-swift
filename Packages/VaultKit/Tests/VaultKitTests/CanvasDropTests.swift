import Foundation
import Testing
@testable import VaultKit

@Suite struct CanvasDropTests {
    /// A root as the folder panel and a restored bookmark give it, ending in `/`.
    private let pickedRoot = URL(filePath: "/Users/ana/Notas/", directoryHint: .isDirectory)
    /// A root as the debug driver builds it from a path, without the `/`.
    private let typedRoot = URL(filePath: "/Users/ana/Notas", directoryHint: .notDirectory)

    @Test func findsAFileInTheVaultWhicheverWayTheRootWasGiven() {
        let note = URL(filePath: "/Users/ana/Notas/Projetos/Roteiro.md")
        #expect(pickedRoot.path(percentEncoded: false).hasSuffix("/"))
        #expect(CanvasDrop.vaultPath(of: note, root: pickedRoot) == "Projetos/Roteiro.md")
        #expect(CanvasDrop.vaultPath(of: note, root: typedRoot) == "Projetos/Roteiro.md")
    }

    @Test func tellsTheVaultFromFoldersAroundIt() {
        #expect(CanvasDrop.vaultPath(of: URL(filePath: "/Users/ana/Notas", directoryHint: .isDirectory), root: pickedRoot) == "")
        #expect(CanvasDrop.vaultPath(of: URL(filePath: "/Users/ana/Notas2/Nota.md"), root: pickedRoot) == nil)
        #expect(CanvasDrop.vaultPath(of: URL(filePath: "/Users/ana/", directoryHint: .isDirectory), root: pickedRoot) == nil)
        #expect(CanvasDrop.vaultPath(of: URL(filePath: "/Users/ana/Notas/../Outra/Nota.md"), root: pickedRoot) == nil)
    }

    @Test func matchesNamesWithEmojiAndAccentsInEitherNormalization() {
        let composed = "Di\u{E1}rio"
        let decomposed = "Dia\u{301}rio"
        let root = URL(filePath: "/Users/ana/📓 \(composed)/", directoryHint: .isDirectory)
        let file = URL(filePath: "/Users/ana/📓 \(decomposed)/Ação/Reunião.md")
        #expect(CanvasDrop.vaultPath(of: file, root: root) == "Ação/Reunião.md")
    }

    @Test func followsSymlinksToTheVault() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CanvasDropTests-\(UUID().uuidString)")
        let vault = folder.appending(path: "Vault", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vault.appending(path: "Sub"), withIntermediateDirectories: true)
        let link = folder.appending(path: "Atalho")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: vault)
        defer { try? FileManager.default.removeItem(at: folder) }

        let note = vault.appending(path: "Sub/Nota.md")
        try Data().write(to: note)
        #expect(CanvasDrop.vaultPath(of: note, root: URL(filePath: link.path(percentEncoded: false) + "/")) == "Sub/Nota.md")
    }

    @Test func sortsWhatWasDropped() {
        let dropped = [
            URL(filePath: "/Users/ana/Notas/Projetos/Roteiro.md"),
            URL(filePath: "/Users/ana/Notas/Projetos", directoryHint: .isDirectory),
            URL(filePath: "/Users/ana/Downloads/grafico.png"),
            URL(filePath: "/Users/ana/Downloads/Fotos", directoryHint: .isDirectory),
            URL(string: "https://obsidian.md/canvas")!,
            URL(string: "mailto:ana@example.com")!,
        ]
        let sorted = CanvasDrop.sort(dropped, vaultRoot: pickedRoot) { $0.hasDirectoryPath }
        #expect(sorted == [
            .vaultFile("Projetos/Roteiro.md"),
            .vaultFolder("Projetos"),
            .outsideFile(dropped[2]),
            .outsideFolder(dropped[3]),
            .webPage("https://obsidian.md/canvas"),
        ])
    }
}
