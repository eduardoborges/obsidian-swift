import Foundation
import Testing
@testable import VaultKit

@Suite struct FileOperationsTests {
    let vault: URL

    init() throws {
        vault = try copyOfSampleVault()
    }

    private func item(_ path: String) throws -> VaultItem {
        try #require(try VaultScanner.scan(vault).item(atPath: path))
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: vault.appending(path: path).path(percentEncoded: false))
    }

    /// The names in a folder as the disk spells them, which `fileExists` can't tell on a case-insensitive volume.
    private func names(in folder: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: vault.appending(path: folder).path(percentEncoded: false))
    }

    private var isCaseInsensitive: Bool {
        (try? vault.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == false
    }

    // MARK: Names

    @Test func editsTheNameWithoutTheExtension() throws {
        #expect(FileOperations.editableName(of: try item("Áreas/Saúde/Treino.md")) == "Treino")
        #expect(FileOperations.editableName(of: try item("Anexos/grafico-cargas.png")) == "grafico-cargas")
        #expect(FileOperations.editableName(of: try item("Leituras.base")) == "Leituras")
        #expect(FileOperations.editableName(of: try item("Áreas/Saúde")) == "Saúde")
    }

    @Test func refusesNamesObsidianRefusesOnTheMac() {
        #expect(throws: FileNameError.empty) { try FileOperations.validatedName("  ") }
        #expect(throws: FileNameError.startsWithDot) { try FileOperations.validatedName(".oculto") }
        #expect(throws: FileNameError.reservedCharacter("/")) { try FileOperations.validatedName("a/b") }
        #expect(throws: FileNameError.reservedCharacter(":")) { try FileOperations.validatedName("a:b") }
        #expect(throws: FileNameError.reservedCharacter("\\")) { try FileOperations.validatedName("a\\b") }
        #expect(throws: FileNameError.controlCharacter) { try FileOperations.validatedName("a\tb") }
    }

    @Test func acceptsWhatMacOSStores() throws {
        #expect(try FileOperations.validatedName("  Por quê? ") == "Por quê?")
        #expect(try FileOperations.validatedName("Família 👨‍👩‍👧") == "Família 👨‍👩‍👧")
        // Links can't hold these, so a link to the file becomes a Markdown link, but the name is allowed.
        #expect(try FileOperations.validatedName("C# [rascunho]") == "C# [rascunho]")
    }

    @Test func keepsTheExtensionAndDropsATypedOne() throws {
        let treino = try item("Áreas/Saúde/Treino.md")
        #expect(try FileOperations.path(of: treino, renamedTo: "Força") == "Áreas/Saúde/Força.md")
        #expect(try FileOperations.path(of: treino, renamedTo: "Força.md") == "Áreas/Saúde/Força.md")
        #expect(try FileOperations.path(of: treino, renamedTo: "Força.MD") == "Áreas/Saúde/Força.md")
        #expect(try FileOperations.path(of: treino, renamedTo: "Node.js") == "Áreas/Saúde/Node.js.md")
        let image = try item("Anexos/grafico-cargas.png")
        #expect(try FileOperations.path(of: image, renamedTo: "cargas") == "Anexos/cargas.png")
        #expect(try FileOperations.path(of: try item("Áreas/Saúde"), renamedTo: "Saúde.md") == "Áreas/Saúde.md")
    }

    // MARK: Rename

    @Test func renamesANote() throws {
        let path = try FileOperations.rename(try item("Áreas/Saúde/Treino.md"), to: "Força", inVault: vault)
        #expect(path == "Áreas/Saúde/Força.md")
        #expect(exists("Áreas/Saúde/Força.md"))
        #expect(!exists("Áreas/Saúde/Treino.md"))
    }

    @Test func renamesAFolderWithItsFiles() throws {
        let path = try FileOperations.rename(try item("Áreas/Saúde"), to: "Corpo", inVault: vault)
        #expect(path == "Áreas/Corpo")
        #expect(exists("Áreas/Corpo/Treino.md"))
        #expect(!exists("Áreas/Saúde"))
    }

    @Test func refusesANameAnotherFileHas() throws {
        let ideias = try item("Ideias soltas.md")
        #expect(throws: FileOperationError.nameTaken("Bem-vindo.md")) {
            try FileOperations.rename(ideias, to: "Bem-vindo", inVault: vault)
        }
        if isCaseInsensitive {
            #expect(throws: FileOperationError.nameTaken("bem-vindo.md")) {
                try FileOperations.rename(ideias, to: "bem-vindo", inVault: vault)
            }
        }
        #expect(exists("Ideias soltas.md"))
    }

    @Test func changesOnlyTheCase() throws {
        let path = try FileOperations.rename(try item("Áreas/Saúde/Treino.md"), to: "treino", inVault: vault)
        #expect(path == "Áreas/Saúde/treino.md")
        #expect(try names(in: "Áreas/Saúde").contains("treino.md"))
        #expect(try !names(in: "Áreas/Saúde").contains("Treino.md"))
        // Nothing is left behind under the temporary name.
        #expect(try names(in: "Áreas/Saúde").allSatisfy { !$0.hasPrefix(".") })
    }

    @Test func theSameNameChangesNothing() throws {
        let treino = try item("Áreas/Saúde/Treino.md")
        #expect(try FileOperations.rename(treino, to: " Treino ", inVault: vault) == treino.path)
        #expect(exists("Áreas/Saúde/Treino.md"))
    }

    // MARK: Move

    @Test func movesIntoAFolder() throws {
        let path = try FileOperations.move(try item("Ideias soltas.md"), toFolder: "Projetos", inVault: vault)
        #expect(path == "Projetos/Ideias soltas.md")
        #expect(exists("Projetos/Ideias soltas.md"))
        #expect(!exists("Ideias soltas.md"))

        let back = try FileOperations.move(try item("Projetos/Ideias soltas.md"), toFolder: "", inVault: vault)
        #expect(back == "Ideias soltas.md")
        #expect(exists("Ideias soltas.md"))
    }

    @Test func movesAFolder() throws {
        let path = try FileOperations.move(try item("Áreas/Saúde"), toFolder: "Projetos", inVault: vault)
        #expect(path == "Projetos/Saúde")
        #expect(exists("Projetos/Saúde/Treino.md"))
    }

    @Test func refusesToMoveAFolderIntoItself() throws {
        let areas = try item("Áreas")
        #expect(throws: FileOperationError.movesIntoItself) {
            try FileOperations.move(areas, toFolder: "Áreas", inVault: vault)
        }
        #expect(throws: FileOperationError.movesIntoItself) {
            try FileOperations.move(areas, toFolder: "Áreas/Saúde", inVault: vault)
        }
    }

    @Test func movingToItsOwnFolderChangesNothing() throws {
        let treino = try item("Áreas/Saúde/Treino.md")
        #expect(try FileOperations.move(treino, toFolder: "Áreas/Saúde", inVault: vault) == treino.path)
    }

    @Test func numbersANameTheFolderHasAlready() throws {
        try Data("outra".utf8).write(to: vault.appending(path: "Projetos/Bem-vindo.md"))
        let path = try FileOperations.move(try item("Bem-vindo.md"), toFolder: "Projetos", inVault: vault)
        #expect(path == "Projetos/Bem-vindo 1.md")
        #expect(exists("Projetos/Bem-vindo 1.md"))
        #expect(try String(contentsOf: vault.appending(path: "Projetos/Bem-vindo.md"), encoding: .utf8) == "outra")
        #expect(!exists("Bem-vindo.md"))
    }

    @Test func numbersAFolderNameTheFolderHasAlready() throws {
        try FileManager.default.createDirectory(at: vault.appending(path: "Projetos/Saúde"), withIntermediateDirectories: true)
        let path = try FileOperations.move(try item("Áreas/Saúde"), toFolder: "Projetos", inVault: vault)
        #expect(path == "Projetos/Saúde 1")
        #expect(exists("Projetos/Saúde 1/Treino.md"))
    }

    // MARK: Several items

    @Test func leavesOutTheItemsInsideAFolderAlsoPicked() throws {
        let picked = try ["Projetos", "Projetos/Roteiro do app.md", "Leituras.base", "Leituras/Duna.md", "Áreas/Saúde/Treino.md", "Áreas"].map(item)
        // `Leituras.base` starts with the folder's name but isn't inside it.
        #expect(FileOperations.outermost(picked).map(\.path) == ["Projetos", "Leituras.base", "Leituras/Duna.md", "Áreas"])
    }

    @Test func offersTheFoldersEveryItemCanGoTo() throws {
        let folders = ["", "Leituras", "Projetos", "Áreas", "Áreas/Saúde"]
        let books = try ["Leituras/Duna.md", "Leituras/Sapiens.md"].map(item)
        #expect(FileOperations.destinations(for: books, among: folders) == ["", "Projetos", "Áreas", "Áreas/Saúde"])
        // A folder can't go into itself or a folder inside it, and the others then can't go there either.
        let mixed = try ["Áreas", "Bem-vindo.md", "Leituras/Duna.md"].map(item)
        #expect(FileOperations.destinations(for: mixed, among: folders) == ["", "Leituras", "Projetos"])
        #expect(FileOperations.canMove(try item("Bem-vindo.md"), into: "Áreas/Saúde"))
        #expect(!FileOperations.canMove(try item("Áreas"), into: "Áreas/Saúde"))
    }

    @Test func groupsItemsInTheFolderThatHoldsThemAll() throws {
        #expect(FileOperations.commonFolder(of: try ["Leituras/Duna.md", "Leituras/Sapiens.md"].map(item)) == "Leituras")
        #expect(FileOperations.commonFolder(of: try ["Leituras/Duna.md", "Projetos/Visão geral.md"].map(item)) == "")
        #expect(FileOperations.commonFolder(of: try ["Áreas/Saúde/Treino.md", "Áreas/Saúde"].map(item)) == "Áreas")
        // Only the picked folder moves, not the file inside it, so the new folder goes where that folder is.
        #expect(FileOperations.commonFolder(of: try ["Leituras", "Leituras/Duna.md"].map(item)) == "")
    }

    // MARK: Dropped files

    @Test func findsTheVaultPathOfADroppedFile() {
        let base = vault.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // The forms a vault folder's URL comes in: a bookmark and an open panel end it in a slash.
        let roots = [
            URL(filePath: "/" + base),
            URL(filePath: "/" + base + "/"),
            URL(fileURLWithPath: "/" + base, isDirectory: true),
            URL(filePath: "/" + base, directoryHint: .isDirectory),
        ]
        for root in roots {
            #expect(FileOperations.vaultPath(of: root.appending(path: "Áreas/Saúde/Treino.md"), inVault: root) == "Áreas/Saúde/Treino.md")
            #expect(FileOperations.vaultPath(of: URL(filePath: "/" + base + "/Áreas/Saúde/"), inVault: root) == "Áreas/Saúde")
            #expect(FileOperations.vaultPath(of: URL(filePath: "/" + base + "/Bem-vindo.md"), inVault: root) == "Bem-vindo.md")
            // The vault itself, a folder beside it that starts with its name, and a file elsewhere.
            #expect(FileOperations.vaultPath(of: root, inVault: root) == nil)
            #expect(FileOperations.vaultPath(of: URL(filePath: "/" + base + "2/Bem-vindo.md"), inVault: root) == nil)
            #expect(FileOperations.vaultPath(of: URL(filePath: "/tmp/Bem-vindo.md"), inVault: root) == nil)
        }
    }

    // MARK: Delete and new folders

    @Test func deletesToTheVaultsTrashFolder() throws {
        try FileOperations.delete(try item("Ideias soltas.md"), inVault: vault, option: .local)
        #expect(!exists("Ideias soltas.md"))
        #expect(exists(".trash/Ideias soltas.md"))

        // Another file with the name gets a number, so the first stays.
        try Data("de novo".utf8).write(to: vault.appending(path: "Ideias soltas.md"))
        try FileOperations.delete(try item("Ideias soltas.md"), inVault: vault, option: .local)
        #expect(exists(".trash/Ideias soltas 1.md"))

        try FileOperations.delete(try item("Áreas"), inVault: vault, option: .local)
        #expect(exists(".trash/Áreas/Saúde/Treino.md"))
    }

    @Test func fallsBackToTheVaultsTrash() throws {
        // The system trash fails, as on a volume without one, so the file goes to the vault's trash.
        try FileOperations.delete(try item("Ideias soltas.md"), inVault: vault, option: .system) { _ in
            throw CocoaError(.featureUnsupported)
        }
        #expect(!exists("Ideias soltas.md"))
        #expect(exists(".trash/Ideias soltas.md"))
    }

    @Test func deletesForGood() throws {
        try FileOperations.delete(try item("Áreas"), inVault: vault, option: .none)
        #expect(!exists("Áreas"))
        #expect(!exists(".trash"))
    }

    @Test func numbersNewFolders() throws {
        #expect(try FileOperations.createFolder(in: "", inVault: vault) == "Untitled")
        #expect(try FileOperations.createFolder(in: "", inVault: vault) == "Untitled 1")
        #expect(try FileOperations.createFolder(in: "Projetos", inVault: vault) == "Projetos/Untitled")
        #expect(try item("Projetos/Untitled").kind == .folder)
    }

    // MARK: Duplicate and new files

    @Test func duplicatesAFileWithTheNextFreeNumber() throws {
        let note = try item("Áreas/Saúde/Treino.md")
        #expect(try FileOperations.duplicate(note, inVault: vault) == "Áreas/Saúde/Treino 1.md")
        #expect(try FileOperations.duplicate(note, inVault: vault) == "Áreas/Saúde/Treino 2.md")
        let original = try String(contentsOf: note.url, encoding: .utf8)
        #expect(try String(contentsOf: vault.appending(path: "Áreas/Saúde/Treino 1.md"), encoding: .utf8) == original)
        #expect(try FileOperations.duplicate(try item("Anexos/grafico-cargas.png"), inVault: vault) == "Anexos/grafico-cargas 1.png")
        #expect(try FileOperations.duplicate(try item("Leituras.base"), inVault: vault) == "Leituras 1.base")
    }

    @Test func duplicatesAFolderWithEverythingInIt() throws {
        try FileManager.default.createDirectory(at: vault.appending(path: "Versão 1.2"), withIntermediateDirectories: false)
        try Data("x".utf8).write(to: vault.appending(path: "Versão 1.2/Nota.md"))
        #expect(try FileOperations.duplicate(try item("Versão 1.2"), inVault: vault) == "Versão 1.2 1")
        #expect(exists("Versão 1.2 1/Nota.md"))
        #expect(try FileOperations.duplicate(try item("Leituras"), inVault: vault) == "Leituras 1")
        #expect(try names(in: "Leituras 1").count == names(in: "Leituras").count)
    }

    @Test func createsAFileWithTheNextFreeName() throws {
        let contents = Data("{}".utf8)
        #expect(try FileOperations.createFile(named: "Untitled.canvas", contents: contents, in: "", inVault: vault) == "Untitled.canvas")
        #expect(try FileOperations.createFile(named: "Untitled.canvas", contents: contents, in: "", inVault: vault) == "Untitled 1.canvas")
        #expect(try FileOperations.createFile(named: "Untitled.canvas", contents: contents, in: "Projetos", inVault: vault) == "Projetos/Untitled.canvas")
        #expect(try Data(contentsOf: vault.appending(path: "Projetos/Untitled.canvas")) == contents)
        #expect(try item("Untitled 1.canvas").kind == .canvas)
    }

    @Test func aNewCanvasIsEmptyAndReadsBack() throws {
        let text = CanvasFile().text
        #expect(text == "{\n\t\"nodes\":[],\n\t\"edges\":[]\n}")
        let canvas = try CanvasFile(parsing: text)
        #expect(canvas.nodes.isEmpty && canvas.edges.isEmpty && canvas.problems.isEmpty)
    }
}

/// Duplicate and dropped files where the vault reaches files through symbolic links.
@Suite struct LinkedFileOperationTests {
    let vault: URL
    let outside: URL

    /// A vault with `Notas/Dia.md`, next to a folder outside it that holds `Fora.md`, a hidden file and a link
    /// back to itself.
    init() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DuplicateLinks-\(UUID().uuidString)")
        vault = root.appending(path: "Cofre")
        outside = root.appending(path: "Externo")
        try FileManager.default.createDirectory(at: vault.appending(path: "Notas"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("dia".utf8).write(to: vault.appending(path: "Notas/Dia.md"))
        try Data("fora".utf8).write(to: outside.appending(path: "Fora.md"))
        try Data("oculto".utf8).write(to: outside.appending(path: ".oculto"))
        try FileManager.default.createSymbolicLink(at: outside.appending(path: "Eco"), withDestinationURL: outside)
    }

    private func item(_ path: String) throws -> VaultItem {
        try #require(try VaultScanner.scan(vault).item(atPath: path))
    }

    private func isLink(_ path: String) throws -> Bool {
        try vault.appending(path: path).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true
    }

    /// Saves the way `NoteStore` does, which follows a link in a folder above the file.
    private func edit(_ path: String) throws {
        try Data("editado".utf8).write(to: vault.appending(path: path), options: .atomic)
    }

    private var original: String {
        get throws { try String(contentsOf: outside.appending(path: "Fora.md"), encoding: .utf8) }
    }

    @Test func copiesALinkedFolderAsFilesOfItsOwn() throws {
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Ligada"), withDestinationURL: outside)

        #expect(try FileOperations.duplicate(try item("Ligada"), inVault: vault) == "Ligada 1")
        #expect(try !isLink("Ligada 1"))
        #expect(try String(contentsOf: vault.appending(path: "Ligada 1/Fora.md"), encoding: .utf8) == "fora")
        #expect(try String(contentsOf: vault.appending(path: "Ligada 1/.oculto"), encoding: .utf8) == "oculto")
        // The link back to the folder stays a link, so the copy ends, and the scan leaves it out.
        #expect(try isLink("Ligada 1/Eco"))
        #expect(try VaultScanner.scan(vault).allFiles.map(\.path).filter { $0.hasPrefix("Ligada 1/") } == ["Ligada 1/Fora.md"])

        try edit("Ligada 1/Fora.md")
        try FileManager.default.removeItem(at: vault.appending(path: "Ligada 1"))
        #expect(try original == "fora")
    }

    @Test func copiesALinkedFolderInsideAFolder() throws {
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/Ligada"), withDestinationURL: outside)
        // A link to a folder in the vault, which the scan doesn't follow, stays a link.
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Notas/Atalho"), withDestinationURL: vault.appending(path: "Notas"))

        #expect(try FileOperations.duplicate(try item("Notas"), inVault: vault) == "Notas 1")
        #expect(try !isLink("Notas 1/Ligada"))
        #expect(try isLink("Notas 1/Atalho"))
        try edit("Notas 1/Ligada/Fora.md")
        #expect(try original == "fora")
    }

    @Test func copiesALinkedNoteAsAFile() throws {
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Atalho.md"), withDestinationURL: outside.appending(path: "Fora.md"))

        #expect(try FileOperations.duplicate(try item("Atalho.md"), inVault: vault) == "Atalho 1.md")
        #expect(try !isLink("Atalho 1.md"))
        #expect(try String(contentsOf: vault.appending(path: "Atalho 1.md"), encoding: .utf8) == "fora")
    }

    @Test func findsTheVaultPathOfAFileInALinkedFolder() throws {
        try FileManager.default.createSymbolicLink(at: vault.appending(path: "Ligada"), withDestinationURL: outside)

        // As a row dragged from the sidebar gives them, through the link.
        #expect(FileOperations.vaultPath(of: try item("Ligada/Fora.md").url, inVault: vault) == "Ligada/Fora.md")
        #expect(FileOperations.vaultPath(of: try item("Ligada").url, inVault: vault) == "Ligada")
        // A file outside the vault is still outside, whichever way it's named.
        #expect(FileOperations.vaultPath(of: outside.appending(path: "Fora.md"), inVault: vault) == nil)
        // The vault named through a link, as `/tmp` is for `/private/tmp`.
        let alias = vault.deletingLastPathComponent().appending(path: "Atalho do cofre")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: vault)
        #expect(FileOperations.vaultPath(of: alias.appending(path: "Notas/Dia.md"), inVault: vault) == "Notas/Dia.md")
        #expect(FileOperations.vaultPath(of: vault.appending(path: "Notas/Dia.md"), inVault: alias) == "Notas/Dia.md")
    }
}
