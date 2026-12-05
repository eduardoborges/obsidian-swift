import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VaultKit

@Suite struct AttachmentImporterTests {
    /// A vault and a folder beside it for the files that come from outside, removed when the test ends.
    final class Sandbox {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AttachmentImporterTests-\(UUID().uuidString)")
        var vault: URL { folder.appending(path: "Vault") }
        var outside: URL { folder.appending(path: "Downloads") }

        init() throws {
            try FileManager.default.createDirectory(at: vault.appending(path: "Projetos"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        func importer(attachmentFolder: String = "/") -> AttachmentImporter {
            var settings = AppSettings()
            settings.attachmentFolderPath = attachmentFolder
            return AttachmentImporter(vault: vault, settings: settings)
        }

        /// A file in the Downloads folder holding its own name.
        func download(_ name: String) throws -> URL {
            let url = outside.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }

        func contents(_ path: String) -> String? {
            (try? Data(contentsOf: vault.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
        }

        func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: vault.appending(path: path).path(percentEncoded: false))
        }
    }

    // MARK: Sorting

    @Test func sortsWhatWasPastedOrDropped() throws {
        let sandbox = try Sandbox()
        let importer = sandbox.importer()
        let folders: Set<String> = ["Projetos", "Fotos", "Vault"]
        let items = importer.sort([
            sandbox.vault.appending(path: "Projetos/Roteiro.md"),
            sandbox.vault.appending(path: "Projetos"),
            sandbox.vault,
            sandbox.outside.appending(path: "grafico.PNG"),
            sandbox.outside.appending(path: "notas.zip"),
            sandbox.outside.appending(path: "Fotos"),
            URL(string: "https://obsidian.md")!,
        ]) { folders.contains($0.lastPathComponent) }
        #expect(items == [
            .vaultFile("Projetos/Roteiro.md"),
            .folder("Projetos"),
            .folder("Vault"),
            .outsideFile(sandbox.outside.appending(path: "grafico.PNG")),
            // Obsidian imports a file in any format, including ones it can't open.
            .outsideFile(sandbox.outside.appending(path: "notas.zip")),
            .folder("Fotos"),
        ])
    }

    @Test(arguments: [
        ("/", "Projetos/Nota.md", ""),
        ("", "Projetos/Nota.md", ""),
        ("./", "Projetos/Nota.md", "Projetos"),
        ("./", "Nota.md", ""),
        ("./Anexos", "Projetos/Nota.md", "Projetos/Anexos"),
        ("Anexos/Imagens", "Projetos/Nota.md", "Anexos/Imagens"),
    ])
    func followsTheAttachmentFolderSetting(setting: String, notePath: String, folder: String) throws {
        #expect(try Sandbox().importer(attachmentFolder: setting).folder(forNoteAt: notePath) == folder)
    }

    // MARK: Copying

    @Test func copiesAFileIntoTheVaultFolderByDefault() throws {
        let sandbox = try Sandbox()
        let path = try sandbox.importer().copy(try sandbox.download("grafico.png"), forNoteAt: "Projetos/Nota.md")
        #expect(path == "grafico.png")
        #expect(sandbox.contents("grafico.png") == "grafico.png")
        // A copy, so the file outside stays.
        #expect(FileManager.default.fileExists(atPath: sandbox.outside.appending(path: "grafico.png").path(percentEncoded: false)))
    }

    @Test func createsTheSubfolderUnderTheNoteOnFirstUse() throws {
        let sandbox = try Sandbox()
        let importer = sandbox.importer(attachmentFolder: "./Anexos")
        #expect(!sandbox.exists("Projetos/Anexos"))
        let path = try importer.copy(try sandbox.download("laudo.pdf"), forNoteAt: "Projetos/Nota.md")
        #expect(path == "Projetos/Anexos/laudo.pdf")
        #expect(sandbox.contents("Projetos/Anexos/laudo.pdf") == "laudo.pdf")
    }

    @Test func writesAFolderPathWithoutDotDot() throws {
        let sandbox = try Sandbox()
        let path = try sandbox.importer(attachmentFolder: "./../Anexos").copy(try sandbox.download("foto.png"), forNoteAt: "Projetos/Nota.md")
        #expect(path == "Anexos/foto.png")
        #expect(sandbox.contents("Anexos/foto.png") == "foto.png")
    }

    @Test func numbersANameThatsTakenInTheFolder() throws {
        let sandbox = try Sandbox()
        try Data("old".utf8).write(to: sandbox.vault.appending(path: "foto.png"))
        let importer = sandbox.importer()
        let source = try sandbox.download("foto.png")
        // Several files in one paste, two of them with the same name.
        let paths = try [source, source].map { try importer.copy($0, forNoteAt: "Nota.md") }
        #expect(paths == ["foto 1.png", "foto 2.png"])
        #expect(sandbox.contents("foto.png") == "old")
        #expect(sandbox.contents("foto 2.png") == "foto.png")
    }

    @Test func refusesAFolderOutsideTheVault() throws {
        let sandbox = try Sandbox()
        let importer = sandbox.importer(attachmentFolder: "../Fora")
        #expect(throws: AttachmentImportError.folderOutsideVault("../Fora")) {
            try importer.copy(try sandbox.download("foto.png"), forNoteAt: "Nota.md")
        }
        #expect(!FileManager.default.fileExists(atPath: sandbox.folder.appending(path: "Fora").path(percentEncoded: false)))
    }

    // MARK: Pasted pictures

    @Test func namesAPastedPictureForTheLocalTime() throws {
        let saoPaulo = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        // 2026-11-30 17:23:05 UTC is 14:23:05 in São Paulo.
        let date = Date(timeIntervalSince1970: 1_796_059_385)
        #expect(AttachmentImporter.pastedImageName(at: date, timeZone: saoPaulo) == "Pasted image 20261130142305.png")
        #expect(AttachmentImporter.pastedImageName(at: date, timeZone: .gmt) == "Pasted image 20261130172305.png")
    }

    @Test func numbersTwoPicturesPastedInTheSameSecond() throws {
        let sandbox = try Sandbox()
        let importer = sandbox.importer(attachmentFolder: "Anexos")
        let png = try #require(Self.picture(as: .png))
        let date = Date()
        let name = AttachmentImporter.pastedImageName(at: date)
        let first = try importer.writePastedImage(png, at: date, forNoteAt: "Nota.md")
        let second = try importer.writePastedImage(png, at: date, forNoteAt: "Nota.md")
        #expect(first == "Anexos/\(name)")
        #expect(second == "Anexos/\(name.dropLast(4)) 1.png")
        #expect(try Data(contentsOf: sandbox.vault.appending(path: second)) == png)
    }

    @Test func keepsPNGDataAndConvertsOtherPictures() throws {
        let png = try #require(Self.picture(as: .png))
        #expect(AttachmentImporter.pngData(fromImageData: png) == png)

        let tiff = try #require(Self.picture(as: .tiff))
        let converted = try #require(AttachmentImporter.pngData(fromImageData: tiff))
        let source = try #require(CGImageSourceCreateWithData(converted as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 3)
    }

    @Test func refusesDataThatIsntAPicture() throws {
        let sandbox = try Sandbox()
        #expect(AttachmentImporter.pngData(fromImageData: Data("not a picture".utf8)) == nil)
        #expect(throws: AttachmentImportError.unreadableImage) {
            try sandbox.importer().writePastedImage(Data("not a picture".utf8), at: Date(), forNoteAt: "Nota.md")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.vault.path(percentEncoded: false)) == ["Projetos"])
    }

    @Test func savesADroppedJPEGAsItIsAndOtherPicturesAsPNG() throws {
        let sandbox = try Sandbox()
        let importer = sandbox.importer(attachmentFolder: "Anexos")
        let date = Date()
        let name = AttachmentImporter.pastedImageName(at: date)
        #expect(AttachmentImporter.pastedImageName(at: date, fileExtension: "jpg") == name.dropLast(4) + ".jpg")

        let jpeg = try #require(Self.picture(as: .jpeg))
        let jpegPath = try importer.writeDroppedImage(jpeg, at: date, forNoteAt: "Nota.md")
        #expect(jpegPath == "Anexos/\(name.dropLast(4)).jpg")
        #expect(try Data(contentsOf: sandbox.vault.appending(path: jpegPath)) == jpeg)

        let tiff = try #require(Self.picture(as: .tiff))
        let tiffPath = try importer.writeDroppedImage(tiff, at: date, forNoteAt: "Nota.md")
        #expect(tiffPath == "Anexos/\(name)")
        let saved = try Data(contentsOf: sandbox.vault.appending(path: tiffPath))
        #expect(AttachmentImporter.pngData(fromImageData: saved) == saved)

        let png = try #require(Self.picture(as: .png))
        let pngPath = try importer.writeDroppedImage(png, at: date, forNoteAt: "Nota.md")
        #expect(pngPath == "Anexos/\(name.dropLast(4)) 1.png")
        #expect(try Data(contentsOf: sandbox.vault.appending(path: pngPath)) == png)

        #expect(throws: AttachmentImportError.unreadableImage) {
            try importer.writeDroppedImage(Data("not a picture".utf8), at: date, forNoteAt: "Nota.md")
        }
    }

    /// A 3 by 2 red picture.
    private static func picture(as type: UTType) -> Data? {
        let context = CGContext(
            data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        guard let image = context?.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    // MARK: Pasting

    @Test func pastesFilesFirstThenTextThenAPicture() {
        // The Finder's Copy puts the file, its name and its icon.
        #expect(AttachmentImporter.paste(hasFileURLs: true, text: "foto.png", hasPicture: true) == .files)
        // A screenshot.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: nil, hasPicture: true) == .picture)
        // Cells copied from a spreadsheet come with a picture of them.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "a\tb", hasPicture: true) == .text)
        // A browser's Copy Image puts the picture's address beside it.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: " https://example.com/foto.png\n", hasPicture: true) == .picture)
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "https://example.com/foto.png", hasPicture: false) == .text)
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "veja https://example.com", hasPicture: true) == .text)
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "  ", hasPicture: true) == .picture)
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: nil, hasPicture: false) == nil)
    }

    @Test func htmlPastesAsMarkdownUnlessFilesCome() {
        let html = "<table><tr><td>a</td><td>b</td></tr></table>"
        // Spreadsheet cells come as HTML, text and a picture, and paste as a table.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "a\tb", hasPicture: true, html: html)
            == .markdown("|   |   |\n|---|---|\n|a|b|"))
        #expect(AttachmentImporter.paste(hasFileURLs: true, text: "a\tb", hasPicture: false, html: html) == .files)
        // With the setting off there's no HTML to convert.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: "a\tb", hasPicture: true, html: nil) == .text)
        // A browser's Copy Image puts an `<img>` next to the picture.
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: nil, hasPicture: true, html: #"<img src="https://example.com/p.png">"#) == .picture)
        #expect(AttachmentImporter.paste(hasFileURLs: false, text: nil, hasPicture: false, html: "<p></p>") == nil)
    }

    @Test func htmlInsideALinkOrCodePastesAsPlainText() {
        func paste(_ kind: AttachmentImporter.Paste?, over marked: String) -> AttachmentImporter.Paste? {
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            return AttachmentImporter.paste(kind, over: selection, in: text)
        }
        let copyLink = AttachmentImporter.Paste.markdown("[https://example.com](https://example.com)")
        #expect(paste(copyLink, over: "[⟦Obsidian⟧](https://obsidian.md)") == .text)
        #expect(paste(copyLink, over: "```\ncode|\n```") == .text)
        #expect(paste(copyLink, over: "    |code") == .text)
        #expect(paste(copyLink, over: "A [[|]]") == .text)
        #expect(paste(copyLink, over: "C `|`") == .text)
        // In the properties, where Markdown would break the YAML.
        #expect(paste(copyLink, over: "---\nlink: |\ntags:\n  - um\n---\n# T") == .text)
        #expect(paste(.markdown("**Bold** text"), over: "---\ntitle: ⟦x⟧\n---\nbody") == .text)
        #expect(paste(copyLink, over: "---\nlink: x\n---\n|body") == copyLink)
        #expect(paste(copyLink, over: "Try |Obsidian") == copyLink)
        #expect(paste(copyLink, over: "⟦[Obsidian](https://obsidian.md)⟧") == copyLink)
        // Files and pictures go in as they do anywhere else.
        #expect(paste(.picture, over: "[Obs|idian](https://obsidian.md)") == .picture)
        #expect(paste(.files, over: "[Obs|idian](https://obsidian.md)") == .files)
        #expect(paste(nil, over: "[Obs|idian](https://obsidian.md)") == nil)
    }

    // MARK: Dropping

    @Test func dropsFilesThenPromisedFilesThenAPicture() {
        // The Finder drags file URLs with their names.
        #expect(AttachmentImporter.drop(hasFileURLs: true, promisedFileTypes: ["public.png"], hasPicture: true, text: "foto.png") == .files)
        // Photos and Mail promise their files, and a promised file comes before a picture of it.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["public.heic"], hasPicture: false, text: nil) == .promisedFiles)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["public.jpeg"], hasPicture: true, text: nil) == .promisedFiles)
        // A file's name doesn't beat the file, as with the Finder's.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["com.adobe.pdf"], hasPicture: false, text: "relatorio.pdf") == .promisedFiles)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: true, text: "  ") == .picture)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: false, text: "texto") == .text)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: false, text: nil) == .text)
    }

    @Test func dropsTheImageABrowserDrags() {
        let address = "https://example.com/images/foto.png"
        let image = #"<meta charset="utf-8"><img src="https://example.com/images/foto.png">"#
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: true, text: address, html: image, url: address) == .picture)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["public.png"], hasPicture: true, text: address, html: image, url: address) == .promisedFiles)
        // An older app names the promised type by its extension.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["png"], hasPicture: false, text: address, url: address) == .promisedFiles)
        // The address alone, with the setting off so there's no HTML to read.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: true, text: nil, url: address) == .picture)
    }

    @Test func dropsTextObsidianReadsBeforeFiles() {
        let address = "https://example.com/images/foto.png"
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["public.png"], hasPicture: true, text: "# Nota", markdown: "# Nota") == .text)
        // A selection of a web page with a picture in it.
        #expect(AttachmentImporter.drop(
            hasFileURLs: false, promisedFileTypes: ["public.png"], hasPicture: true, text: "Legenda",
            html: #"<p>Legenda</p><img src="https://example.com/images/foto.png">"#
        ) == .text)
        // A link whose text isn't its address.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: true, text: "Foto", url: address) == .text)
        // A message's address with a promise of its file, as Mail can drag one.
        let message = "message:%3C1234@example.com%3E"
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["com.apple.mail.email"], hasPicture: false, text: nil, url: message) == .text)
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["com.apple.mail.email"], hasPicture: false, text: message, url: message) == .text)
        // A web page's address that comes with a promised file of another kind, like a `.webloc`.
        let page = "https://obsidian.md"
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: ["com.apple.web-internet-location"], hasPicture: false, text: page, url: page) == .text)
        // Spreadsheet cells come with a picture of them, as for a paste.
        #expect(AttachmentImporter.drop(hasFileURLs: false, promisedFileTypes: [], hasPicture: true, text: "a\tb") == .text)
    }

    @Test(arguments: [
        // Right after typing the opening fence at the end of the note, and further into that block.
        ("Intro\n\n```swift\n‸", true),
        ("Intro\n\n```swift\nlet x = 1\n‸", true),
        ("Intro\n\n```swift\nlet x = 1‸", true),
        ("Intro\n\n```swift\n\n‸let x = 1\n```\n", true),
        // Right after typing the opening fence on the note's last line, with or without a language.
        ("Intro\n\n```‸", true),
        ("Intro\n\n```swift‸", true),
        ("Intro\n\n~~~‸", true),
        ("```‸", true),
        // Past a block that's closed, and in plain text.
        ("Intro\n\n```swift\nlet x = 1\n```\n‸", false),
        ("Intro\n\n```swift\nlet x = 1\n```\n\nDepois‸", false),
        ("Intro\n\ntexto ```‸", false),
        ("Intro‸", false),
    ])
    func pastesOnlyTextInCode(marked: String, isInCode: Bool) {
        let location = (marked as NSString).range(of: "‸").location
        let text = marked.replacingOccurrences(of: "‸", with: "") as NSString
        #expect(AttachmentImporter.isInCode(location, in: text, tracker: LivePreviewTracker(text)) == isInCode)
    }

    @Test func movesThePlaceAPasteGoesWithTheEditsMeanwhile() {
        let caret = NSRange(location: 10, length: 0)
        // Typing before it, at it and after it.
        #expect(AttachmentImporter.target(caret, after: .init(range: NSRange(location: 2, length: 3), changeInLength: 3)) == NSRange(location: 13, length: 0))
        #expect(AttachmentImporter.target(caret, after: .init(range: NSRange(location: 10, length: 1), changeInLength: 1)) == NSRange(location: 11, length: 0))
        #expect(AttachmentImporter.target(caret, after: .init(range: NSRange(location: 12, length: 1), changeInLength: 1)) == caret)
        // Deleting the characters right before it.
        #expect(AttachmentImporter.target(caret, after: .init(range: NSRange(location: 8, length: 0), changeInLength: -2)) == NSRange(location: 8, length: 0))
        // Replacing the text around it.
        #expect(AttachmentImporter.target(caret, after: .init(range: NSRange(location: 0, length: 30), changeInLength: 5)) == nil)

        let selection = NSRange(location: 10, length: 4)
        #expect(AttachmentImporter.target(selection, after: .init(range: NSRange(location: 0, length: 1), changeInLength: 1)) == NSRange(location: 11, length: 4))
        #expect(AttachmentImporter.target(selection, after: .init(range: NSRange(location: 12, length: 0), changeInLength: -1)) == nil)
    }

    // MARK: Links

    @Test func embedsAttachmentsAndCopiesAndLinksNotesOnePerLine() throws {
        let tree = vaultFiles(["Projetos/Nota.md", "Anexos/foto.png", "Outra/foto.png", "Anexos/grafico.png", "Roteiro.md", "Leituras.base"])
        func file(_ path: String) throws -> VaultItem { try #require(tree.first { $0.path == path }) }
        let files = [try file("Anexos/grafico.png"), try file("Anexos/foto.png"), try file("Roteiro.md"), try file("Leituras.base")]

        let wikilinks = LinkFormatter(resolver: LinkResolver(tree: tree))
        #expect(AttachmentImporter.markdown(for: files, from: "Projetos/Nota.md", formatter: wikilinks)
            == "![[grafico.png]]\n![[Anexos/foto.png]]\n[[Roteiro]]\n[[Leituras.base]]")

        // A note copied in from the Finder is embedded, like any file pasted or dropped from outside the vault.
        #expect(AttachmentImporter.markdown(for: files, copied: ["Roteiro.md"], from: "Projetos/Nota.md", formatter: wikilinks)
            == "![[grafico.png]]\n![[Anexos/foto.png]]\n![[Roteiro]]\n[[Leituras.base]]")

        let markdown = LinkFormatter(resolver: LinkResolver(tree: tree), format: .relative, usesMarkdownLinks: true)
        #expect(AttachmentImporter.markdown(for: [try file("Anexos/grafico.png")], from: "Projetos/Nota.md", formatter: markdown)
            == "![](../Anexos/grafico.png)")
    }

    @Test func linksAFileTheVaultLeavesOutForItsFormat() throws {
        let root = URL(filePath: "/Vault")
        #expect(AttachmentImporter.unlistedFile(atPath: "Anexos/arquivo.zip", in: root, showsUnsupportedFiles: false)
            == VaultItem(url: root.appending(path: "Anexos/arquivo.zip"), path: "Anexos/arquivo.zip", kind: .attachment, children: nil))
        // With that setting on, or for a format Obsidian opens, the vault lists the file, so one it leaves out is hidden.
        #expect(AttachmentImporter.unlistedFile(atPath: "arquivo.zip", in: root, showsUnsupportedFiles: true) == nil)
        #expect(AttachmentImporter.unlistedFile(atPath: "foto.png", in: root, showsUnsupportedFiles: false) == nil)
        // A name that starts with a period is hidden whatever its format.
        #expect(AttachmentImporter.unlistedFile(atPath: ".arquivo.zip", in: root, showsUnsupportedFiles: false) == nil)
        #expect(AttachmentImporter.unlistedFile(atPath: ".anexos/arquivo.zip", in: root, showsUnsupportedFiles: false) == nil)
    }

    @Test func putsLinksUnderATableOnALineOfTheirOwn() throws {
        let links = "![[a.png]]\n![[b.png]]"
        let length = (links as NSString).length
        let text = "| a | b |\n| - | - |\n| 1 | 2 |\n\nDepois\n" as NSString
        let tables = LivePreview.analyze(text as String).renderedTables
        let blank = NSMaxRange(try #require(tables.first).range)
        let edit = AttachmentImporter.insertion(of: links, at: NSRange(location: blank, length: 0), in: text, tables: tables)
        #expect(edit == TextEdit(range: NSRange(location: blank, length: 0), replacement: "\n" + links + "\n", caret: blank + 1 + length))
        // The editor's rule for typing under a table takes the edit as it is, so the links go in with one change.
        #expect(tables.allSatisfy { $0.separatedTyping(edit.replacement, at: edit.range.location, in: text) == nil })

        let endsInTable = "| a | b |\n| - | - |\n| 1 | 2 |\n" as NSString
        let endTables = LivePreview.analyze(endsInTable as String).renderedTables
        let end = NSRange(location: endsInTable.length, length: 0)
        #expect(AttachmentImporter.insertion(of: links, at: end, in: endsInTable, tables: endTables).replacement == "\n" + links)

        // Anywhere else they go in as they are.
        let paragraph = NSRange(location: blank + 1, length: 0)
        #expect(AttachmentImporter.insertion(of: links, at: paragraph, in: text, tables: tables)
            == TextEdit(range: paragraph, replacement: links, caret: blank + 1 + length))
    }
}
