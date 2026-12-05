import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Why a pasted or dropped file couldn't be added to the vault.
public enum AttachmentImportError: Error, Equatable, LocalizedError {
    /// The attachment folder setting leads out of the vault, as `../Anexos` would.
    case folderOutsideVault(String)
    /// The pasted or dropped data isn't a picture ImageIO can read.
    case unreadableImage

    public var errorDescription: String? {
        switch self {
        case .folderOutsideVault(let folder): "The attachment folder “\(folder)” isn’t inside the vault."
        case .unreadableImage: "The picture couldn’t be read."
        }
    }
}

/// Adds files pasted or dropped into a note to the vault, as Obsidian does with attachments. A copy goes into the
/// folder the Files and links settings give new attachments, under a name no file there has yet. A file that's in the
/// vault already stays where it is.
///
/// Copying and writing go through a file coordinator and block, so they belong off the main thread.
public struct AttachmentImporter: Sendable {
    /// What a pasted or dropped file URL turns into.
    public enum Item: Equatable, Sendable {
        /// A file in the vault, by its vault path, which is linked where it is.
        case vaultFile(String)
        /// A file from outside the vault, which is copied in whatever its format, as Obsidian imports any file.
        case outsideFile(URL)
        /// A folder, by its name. It isn't added, since it could hold any number of files.
        case folder(String)
    }

    public let root: URL
    /// Where attachments go and, for the app, how links to them are written.
    public let settings: AppSettings

    public init(vault root: URL, settings: AppSettings) {
        self.root = root
        self.settings = settings
    }

    /// Reads the settings from the vault's `app.json`.
    public init(vault root: URL) {
        self.init(vault: root, settings: AppSettings(vault: root))
    }

    /// Sorts pasted or dropped URLs. `isFolder` says whether a file URL names a folder. Web addresses are left out.
    public func sort(_ urls: [URL], isFolder: (URL) -> Bool) -> [Item] {
        CanvasDrop.sort(urls, vaultRoot: root, isFolder: isFolder).compactMap { dropped in
            switch dropped {
            case .vaultFile(let path):
                return .vaultFile(path)
            case .vaultFolder(let path):
                return .folder(path.isEmpty ? root.lastPathComponent : (path as NSString).lastPathComponent)
            case .outsideFile(let url):
                return .outsideFile(url)
            case .outsideFolder(let url):
                return .folder(url.lastPathComponent)
            case .webPage:
                return nil
            }
        }
    }

    /// The vault folder new attachments of the note at `notePath` go to, `""` for the vault folder, from the
    /// `attachmentFolderPath` setting. `/` or nothing is the vault folder, `./` the note's folder, `./name` a folder
    /// inside it and any other path a folder from the vault's root.
    public func folder(forNoteAt notePath: String) -> String {
        CanvasAttachments.folder(setting: settings.attachmentFolderPath, canvasPath: notePath)
    }

    /// Copies the file at `source` into the attachment folder and returns its vault path. The folder is created if
    /// it isn't there yet, and a name that's taken gets a number, as in `foto 1.png`.
    public func copy(_ source: URL, forNoteAt notePath: String) throws -> String {
        try add(named: source.lastPathComponent, forNoteAt: notePath) { destination in
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var copyError: Error?
            coordinator.coordinate(
                readingItemAt: source, options: .withoutChanges,
                writingItemAt: destination, options: .forReplacing,
                error: &coordinationError
            ) { source, destination in
                do { try FileManager.default.copyItem(at: source, to: destination) } catch { copyError = error }
            }
            if let error = coordinationError ?? copyError { throw error }
        }
    }

    /// Writes `data` as a new file called `name` in the attachment folder and returns its vault path, numbering the
    /// name when it's taken.
    public func write(_ data: Data, named name: String, forNoteAt notePath: String) throws -> String {
        try add(named: name, forNoteAt: notePath) { destination in
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordinationError) { url in
                do { try data.write(to: url, options: .withoutOverwriting) } catch { writeError = error }
            }
            if let error = coordinationError ?? writeError { throw error }
        }
    }

    /// Saves a pasted picture as `Pasted image 20261130142305.png`, named for `date`, and returns its vault path.
    /// Data in another format, like the TIFF that apps put on the pasteboard, is converted to PNG first.
    public func writePastedImage(_ data: Data, at date: Date, forNoteAt notePath: String) throws -> String {
        guard let png = Self.pngData(fromImageData: data) else { throw AttachmentImportError.unreadableImage }
        return try write(png, named: Self.pastedImageName(at: date), forNoteAt: notePath)
    }

    /// Saves a picture dropped without a file, as a browser or Photos can drag one, and returns its vault path. Obsidian
    /// names it like a pasted one and keeps JPEG data as it is, so that goes in as `Pasted image 20261130142305.jpg`.
    /// Any other format is saved as a pasted picture is.
    public func writeDroppedImage(_ data: Data, at date: Date, forNoteAt notePath: String) throws -> String {
        guard Self.imageType(of: data) == .jpeg else { return try writePastedImage(data, at: date, forNoteAt: notePath) }
        return try write(data, named: Self.pastedImageName(at: date, fileExtension: "jpg"), forNoteAt: notePath)
    }

    private func add(named name: String, forNoteAt notePath: String, _ make: (URL) throws -> Void) throws -> String {
        let setting = folder(forNoteAt: notePath)
        let rootComponents = root.standardizedFileURL.pathComponents
        let components = (setting.isEmpty ? root : root.appending(path: setting)).standardizedFileURL.pathComponents
        // Only `..` in the setting can lead out, and the folder may not exist yet, so the paths are compared as written.
        guard components.starts(with: rootComponents) else {
            throw AttachmentImportError.folderOutsideVault(setting)
        }
        // A setting like `./../Anexos` stays in the vault. Its path has no `..` here, as the vault lists it.
        let folder = components.dropFirst(rootComponents.count).joined(separator: "/")
        let folderURL = folder.isEmpty ? root : root.appending(path: folder)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let available = CanvasAttachments.availableName(for: name) { candidate in
            FileManager.default.fileExists(atPath: folderURL.appending(path: candidate).path(percentEncoded: false))
        }
        try make(folderURL.appending(path: available))
        return folder.isEmpty ? available : folder + "/" + available
    }

    // MARK: Pasted pictures

    /// The name Obsidian gives a picture pasted at `date`: `Pasted image ` and the local date and time to the second.
    public static func pastedImageName(at date: Date, timeZone: TimeZone = .autoupdatingCurrent, fileExtension: String = "png") -> String {
        "Pasted image " + MomentFormat.string(from: date, format: "YYYYMMDDHHmmss", timeZone: timeZone) + "." + fileExtension
    }

    private static func imageType(of data: Data) -> UTType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return nil }
        return UTType(type)
    }

    /// `data` as PNG: as it is when it's PNG already, or the first image in it converted. Nil when it isn't a picture.
    public static func pngData(fromImageData data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        if imageType(of: data) == .png {
            return data
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    // MARK: Pasting

    /// What Paste adds from a pasteboard.
    public enum Paste: Equatable, Sendable {
        /// The files the pasteboard names, copied in or linked where they are in the vault.
        case files
        /// The picture, saved as `Pasted image ….png`.
        case picture
        /// HTML, converted to Markdown.
        case markdown(String)
        /// The text, as any paste does.
        case text
    }

    /// What Paste adds from a pasteboard holding file URLs, text, a picture or HTML, or nil for nothing. Files come
    /// first, because the Finder's Copy also puts a file's name and icon on the pasteboard. `html` is the HTML to
    /// convert, or nil when Convert pasted HTML to Markdown is off. It goes in as Markdown, as in Obsidian, unless
    /// it's only the `<img>` a browser puts next to a copied picture (see `HTMLToMarkdown.pasted`). Text wins over a
    /// picture, since copying spreadsheet cells puts both there, unless the text is only a web address, which a
    /// browser's Copy Image puts next to the picture.
    public static func paste(hasFileURLs: Bool, text: String?, hasPicture: Bool, html: String? = nil) -> Paste? {
        if hasFileURLs {
            return .files
        }
        if let html, let markdown = HTMLToMarkdown.pasted(html, plainText: text, hasPicture: hasPicture) {
            return .markdown(markdown)
        }
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if hasPicture, text.isEmpty || isWebAddress(text) {
            return .picture
        }
        return text.isEmpty ? nil : .text
    }

    /// `kind` for a paste over `selection` in `note`. Inside a link, an embed, code or the properties, HTML converted
    /// to Markdown gives way to the plain text, so a paste never puts a link inside another one or into code, and
    /// never breaks the properties' YAML. Obsidian doesn't do this: it converts the HTML wherever the caret is. Files
    /// and pictures stay as they are. `analysis` is the editor's, caught up with `note`, or nil to analyze the whole
    /// note here.
    public static func paste(_ kind: Paste?, over selection: NSRange, in note: String, analysis: LivePreviewTracker? = nil) -> Paste? {
        guard case .markdown = kind, LinkPaste.takesPlainText(selection, in: note, analysis: analysis) else { return kind }
        return .text
    }

    // MARK: Dropping

    /// What a drop adds from a drag.
    public enum Drop: Equatable, Sendable {
        /// The files the drag names, copied in or linked where they are in the vault, as for a paste.
        case files
        /// The files another app promised to write, as Photos and Mail drag a photo or an attachment. They're copied in
        /// once written, under the names that app gives them.
        case promisedFiles
        /// The picture, saved as `writeDroppedImage` names it.
        case picture
        /// The drag's text, as `TextDrop` reads it, or nothing.
        case text
    }

    /// What a drop adds from a drag that can hold file URLs, files another app promised (by their types), a picture
    /// and text. File URLs come first, as for a paste. Promised files and pictures come next, unless the drag holds
    /// text Obsidian reads before files: Markdown, HTML that's more than a lone `<img>` (`html` is nil while Convert
    /// pasted HTML to Markdown is off), a link whose text isn't its address, or an address. A browser drags a picture
    /// with its web address as text, as a link and in an `<img>`, so a web address next to a picture, or next to
    /// promised pictures, doesn't count. Any other address goes in, like a Mail message's or a web page's that comes
    /// with a promised `.webloc`. Plain text that isn't a web address also beats a picture, as for a paste.
    public static func drop(
        hasFileURLs: Bool, promisedFileTypes: [String], hasPicture: Bool,
        text: String?, markdown: String? = nil, html: String? = nil, url: String? = nil
    ) -> Drop {
        if hasFileURLs {
            return .files
        }
        let hasPromisedFiles = !promisedFileTypes.isEmpty
        guard hasPromisedFiles || hasPicture else { return .text }
        let comesWithPicture = hasPicture || promisedFileTypes.allSatisfy(isPicture)
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let readsAsText = markdown?.isEmpty == false
            || html.map { HTMLToMarkdown.pasted($0, plainText: text, hasPicture: true) != nil } == true
            || url.map { url in
                !url.isEmpty && (!comesWithPicture || !isWebAddress(url) || !trimmed.isEmpty && TextDrop.link(to: url, text: trimmed) != nil)
            } == true
        if readsAsText {
            return .text
        }
        if hasPromisedFiles {
            return .promisedFiles
        }
        return trimmed.isEmpty || isWebAddress(trimmed) ? .picture : .text
    }

    /// Whether a promised file of type `type`, a UTI or an extension as older apps give it, is a picture.
    private static func isPicture(_ type: String) -> Bool {
        (UTType(type) ?? UTType(filenameExtension: type))?.conforms(to: .image) == true
    }

    private static func isWebAddress(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// Whether a paste or drop at `location` lands in code, where only text goes in. The tracker leaves out the very
    /// end of a note that ends in a code block nobody has closed yet, which is where the caret is right after typing
    /// the opening fence. The editing rules count it as code, and so does this.
    public static func isInCode(_ location: Int, in text: NSString, tracker: LivePreviewTracker) -> Bool {
        tracker.isInsideCode(location) || location == text.length && endsInOpenCode(text)
    }

    /// Whether the very end of `text` is in a code block nobody has closed yet.
    static func endsInOpenCode(_ text: NSString) -> Bool {
        let lineStart = text.lineRange(for: NSRange(location: text.length, length: 0)).location
        var lines = EditingRules.CodeLines(text: text, from: lineStart)
        if lines.contains(lineStart) {
            return true
        }
        // The last line can open the block, as it does right after typing ```.
        lines.pass(text.substring(from: lineStart))
        return lines.contains(text.length)
    }

    /// Where `target` is after `edit`. The target is the place a paste or drop goes once its files are copied. Nil
    /// when the edit replaced text around it or inside it. A caret at either end of the replaced text stays, so the
    /// editor drops its targets itself when it loads the whole note again.
    public static func target(_ target: NSRange, after edit: LivePreviewTracker.Edit) -> NSRange? {
        let replaced = NSRange(location: edit.range.location, length: edit.range.length - edit.changeInLength)
        let isCut = target.length > 0
            ? NSIntersectionRange(replaced, target).length > 0
            : replaced.location < target.location && target.location < NSMaxRange(replaced)
        return isCut ? nil : edit.map(target)
    }

    // MARK: Links

    /// The edit that puts `links` at `target` in `text`, with the caret after them. On the blank line right under a
    /// table they go on a line of their own, as typing there does, or they would read as a row of the table.
    /// - Parameter tables: The tables the editor draws as grids.
    public static func insertion(of links: String, at target: NSRange, in text: NSString, tables: [LivePreview.TableSpan]) -> TextEdit {
        if target.length == 0, let edit = tables.lazy.compactMap({ $0.separatedTyping(links, at: target.location, in: text) }).first {
            return edit
        }
        return TextEdit(range: target, replacement: links, caret: target.location + (links as NSString).length)
    }

    /// The file to link for a pasted or dropped file at `path` that the vault doesn't list, or nil when it gets no
    /// link. While Show all file types is off, the vault leaves out formats Obsidian can't open. Obsidian links such
    /// a file anyway, copied in or not, and the link resolves once the setting is on. A name that starts with a
    /// period stays hidden whatever the setting, so that file gets no link.
    public static func unlistedFile(atPath path: String, in root: URL, showsUnsupportedFiles: Bool) -> VaultItem? {
        guard !showsUnsupportedFiles, !FileFormat.isAccepted(path),
              !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return VaultItem(url: root.appending(path: path), path: path, kind: .attachment, children: nil)
    }

    /// What goes in the note at `notePath` for `files`, one per line. A file copied in gets an embed, as Obsidian
    /// embeds whatever is pasted or dropped from outside the vault. A file that was in the vault already gets an embed
    /// when it's an attachment, like a picture or a PDF, and a link when it's a note, base or canvas, as dragging it
    /// from the sidebar writes it.
    /// - Parameter copied: The vault paths of the files that were copied in.
    public static func markdown(for files: [VaultItem], copied: Set<String> = [], from notePath: String, formatter: LinkFormatter) -> String {
        files
            .map { formatter.link(to: $0, from: notePath, isEmbed: $0.kind == .attachment || copied.contains($0.path)) }
            .joined(separator: "\n")
    }
}
