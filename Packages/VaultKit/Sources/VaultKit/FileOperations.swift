import Foundation

/// Why a name typed for a file or folder can't be used.
public enum FileNameError: Error, Equatable, LocalizedError {
    case empty
    /// The vault hides files and folders whose names start with a dot.
    case startsWithDot
    case reservedCharacter(Character)
    /// A tab or line break, as pasted text can bring.
    case controlCharacter

    public var errorDescription: String? {
        switch self {
        case .empty: "A name can’t be empty."
        case .startsWithDot: "A name that starts with “.” would hide the item."
        case .reservedCharacter(let character): "A name can’t contain “\(character)”."
        case .controlCharacter: "A name can’t contain a tab or a line break."
        }
    }
}

/// Why a rename, move or new folder didn't happen. Nothing changed on disk.
public enum FileOperationError: Error, Equatable, LocalizedError {
    case invalidName(FileNameError)
    /// Another file or folder in the destination has the name, in any case.
    case nameTaken(String)
    /// A folder can't go into itself or into a folder inside it.
    case movesIntoItself

    public var errorDescription: String? {
        switch self {
        case .invalidName(let problem): problem.errorDescription
        case .nameTaken(let name): "The name “\(name)” is already taken. Please choose a different name."
        case .movesIntoItself: "A folder can’t move into itself or into a folder inside it."
        }
    }
}

/// Renames, moves and deletes the vault's files and folders, and creates folders. Each change goes through a
/// file coordinator, so iCloud and other apps that watch the files hear about it.
///
/// Paths are vault paths, as `VaultItem.path` holds them, with `""` for the vault folder. Nothing here
/// updates links: `LinkRewriter` does that once a file has moved.
public enum FileOperations {
    /// What a rename edits: a folder's whole name, and a file's name without its extension, which the rename
    /// keeps, as in Obsidian.
    public static func editableName(of item: VaultItem) -> String {
        item.kind == .folder ? item.url.lastPathComponent : item.url.deletingPathExtension().lastPathComponent
    }

    /// `typed` without the spaces around it, once it passes the checks Obsidian on macOS makes: no `/`, `\` or
    /// `:`, no control characters, and no dot at the start, which would hide the file.
    public static func validatedName(_ typed: String) throws(FileNameError) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            throw .empty
        }
        if name.hasPrefix(".") {
            throw .startsWithDot
        }
        if let character = name.first(where: { $0 == "/" || NewNoteName.reservedCharactersOnMac.contains($0) }) {
            throw .reservedCharacter(character)
        }
        // Only Cc, since emoji join their parts with characters from Cf.
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw .controlCharacter
        }
        return name
    }

    /// The vault path `item` takes with the name `typed`. A file keeps its extension, and typing that extension
    /// too doesn't double it: `Treino.md` renames a note to `Treino`.
    public static func path(of item: VaultItem, renamedTo typed: String) throws(FileOperationError) -> String {
        var name: String
        do {
            name = try validatedName(typed)
        } catch {
            throw .invalidName(error)
        }
        if item.kind != .folder {
            let ext = item.url.pathExtension
            if !ext.isEmpty {
                let typedExtension = "." + ext
                if name.lowercased().hasSuffix(typedExtension.lowercased()), name.count > typedExtension.count {
                    name = String(name.dropLast(typedExtension.count))
                }
                name += typedExtension
            }
        }
        let folder = parent(of: item.path)
        return folder.isEmpty ? name : folder + "/" + name
    }

    /// Gives `item` the name `typed` and returns its new vault path. The same name returns the path unchanged.
    @discardableResult
    public static func rename(_ item: VaultItem, to typed: String, inVault root: URL) throws -> String {
        let path = try path(of: item, renamedTo: typed)
        // Swift compares strings ignoring Unicode normalization, so the same name in another form stays put.
        guard path != item.path else { return item.path }
        try relocate(item, to: path, inVault: root)
        return path
    }

    /// Moves `item` into the folder at `folder` and returns its new vault path. Moving it to the folder it's in
    /// already changes nothing. A name the folder already has gets a number, like `Nota 1.md`, the way Obsidian does it.
    @discardableResult
    public static func move(_ item: VaultItem, toFolder folder: String, inVault root: URL) throws -> String {
        let folder = folder.split(separator: "/").joined(separator: "/")
        if item.kind == .folder, folder == item.path || folder.hasPrefix(item.path + "/") {
            throw FileOperationError.movesIntoItself
        }
        guard folder != parent(of: item.path) else { return item.path }
        let folderURL = folder.isEmpty ? root : root.appending(path: folder)
        let name = freeURL(for: item.url.lastPathComponent, in: folderURL, isFolder: item.kind == .folder).lastPathComponent
        let path = folder.isEmpty ? name : folder + "/" + name
        try relocate(item, to: path, inVault: root)
        return path
    }

    /// Deletes `item` the way the vault's Deleted files setting asks: to the system trash, to the vault's
    /// `.trash` folder, or for good. A folder goes with everything in it.
    public static func delete(_ item: VaultItem, inVault root: URL, option: AppSettings.TrashOption) throws {
        try delete(item, inVault: root, option: option) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }

    /// `systemTrash` moves a file to the system trash. Tests make it fail.
    static func delete(
        _ item: VaultItem, inVault root: URL, option: AppSettings.TrashOption, systemTrash: (URL) throws -> Void
    ) throws {
        switch option {
        case .system:
            do {
                try coordinatedDelete(item.url, systemTrash)
            } catch {
                // Obsidian's `Vault.trash` falls back to the vault's trash when the system's can't take the file, as
                // on a volume without a Trash.
                try delete(item, inVault: root, option: .local, systemTrash: systemTrash)
            }
        case .local:
            let trash = root.appending(path: ".trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try coordinatedMove(from: item.url, to: freeURL(for: item.url.lastPathComponent, in: trash))
        case .none:
            try coordinatedDelete(item.url) { try FileManager.default.removeItem(at: $0) }
        }
    }

    /// Creates `Untitled`, or `Untitled 1` and so on when that's taken, in the folder at `folder`, and returns
    /// its vault path.
    @discardableResult
    public static func createFolder(in folder: String, inVault root: URL) throws -> String {
        let parentURL = folder.isEmpty ? root : root.appending(path: folder)
        let url = freeURL(for: "Untitled", in: parentURL)
        var coordinationError: NSError?
        var createError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { url in
            do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) } catch { createError = error }
        }
        if let error = coordinationError ?? createError { throw error }
        let name = url.lastPathComponent
        return folder.isEmpty ? name : folder + "/" + name
    }

    /// Copies `item` next to itself and returns the copy's vault path. The copy is named the way Obsidian names a
    /// new file whose name is taken: `Treino 1.md`, then `Treino 2.md` and so on. A folder is copied with everything
    /// in it, and a dot in its name doesn't start an extension.
    ///
    /// The copy gets files of its own where the original reaches them through a symbolic link, so editing the copy
    /// leaves the original alone. Only a link the vault doesn't follow, as one to a folder inside the vault, stays
    /// a link in the copy.
    @discardableResult
    public static func duplicate(_ item: VaultItem, inVault root: URL) throws -> String {
        let folder = parent(of: item.path)
        let url = freeURL(for: item.url.lastPathComponent, in: item.url.deletingLastPathComponent(), isFolder: item.kind == .folder)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: item.url, options: [],
            writingItemAt: url, options: .forReplacing,
            error: &coordinationError
        ) { source, destination in
            do {
                try copyFollowingLinks(from: source, to: destination, vault: resolvedComponents(root), around: [])
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
        let name = url.lastPathComponent
        return folder.isEmpty ? name : folder + "/" + name
    }

    /// Copies `source` to `destination`, hidden files included. `copyItem` would copy a link as a link, which leaves
    /// the copy pointing at the original's files. So a link to a file, or to a folder the vault scan follows, is
    /// copied as what it leads to. A link to a folder that overlaps the vault or a folder the copy is inside
    /// (`around`) stays a link, as the scan leaves it out, and a loop of links ends there.
    private static func copyFollowingLinks(from source: URL, to destination: URL, vault: [String], around: [[String]]) throws {
        let values = try source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        var original = source
        var isFolder = values.isDirectory == true
        if values.isSymbolicLink == true {
            let target = source.resolvingSymlinksInPath()
            // A broken link has nothing to copy but itself.
            guard let targetValues = try? target.resourceValues(forKeys: [.isDirectoryKey]) else {
                try FileManager.default.copyItem(at: source, to: destination)
                return
            }
            isFolder = targetValues.isDirectory == true
            let targetComponents = resolvedComponents(target)
            let overlaps = ([vault] + around).contains { targetComponents.starts(with: $0) || $0.starts(with: targetComponents) }
            if isFolder, overlaps {
                try FileManager.default.copyItem(at: source, to: destination)
                return
            }
            original = target
        }
        guard isFolder else {
            try FileManager.default.copyItem(at: original, to: destination)
            return
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let inside = around + [resolvedComponents(original)]
        for child in try FileManager.default.contentsOfDirectory(at: original, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
            try copyFollowingLinks(from: child, to: destination.appending(path: child.lastPathComponent), vault: vault, around: inside)
        }
    }

    private static func resolvedComponents(_ url: URL) -> [String] {
        url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    }

    /// Creates a file named `name`, or `Untitled 1.canvas` and so on when that's taken, holding `contents`, in the
    /// folder at `folder`, and returns its vault path.
    @discardableResult
    public static func createFile(named name: String, contents: Data, in folder: String, inVault root: URL) throws -> String {
        let parentURL = folder.isEmpty ? root : root.appending(path: folder)
        let url = freeURL(for: name, in: parentURL)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { url in
            do { try contents.write(to: url, options: .withoutOverwriting) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
        let created = url.lastPathComponent
        return folder.isEmpty ? created : folder + "/" + created
    }

    // MARK: Moving

    /// Moves `item` to `path`, refusing a name another file has. On a case-insensitive volume a rename that only
    /// changes case finds the file itself at its new name, so it goes through a temporary name.
    private static func relocate(_ item: VaultItem, to path: String, inVault root: URL) throws {
        let source = item.url
        let destination = root.appending(path: path)
        guard FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else {
            try coordinatedMove(from: source, to: destination)
            return
        }
        guard isSameFile(source, destination) else {
            throw FileOperationError.nameTaken(destination.lastPathComponent)
        }
        let temporary = source.deletingLastPathComponent().appending(path: ".\(UUID().uuidString)-\(source.lastPathComponent)")
        try coordinatedMove(from: source, to: temporary)
        do {
            try coordinatedMove(from: temporary, to: destination)
        } catch {
            try? coordinatedMove(from: temporary, to: source)
            throw error
        }
    }

    private static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let left = try? URL(filePath: lhs.path(percentEncoded: false)).resourceValues(forKeys: key).fileResourceIdentifier,
              let right = try? URL(filePath: rhs.path(percentEncoded: false)).resourceValues(forKeys: key).fileResourceIdentifier else {
            return false
        }
        return left.isEqual(right)
    }

    private static func coordinatedMove(from source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: Error?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving,
            writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { source, destination in
            do {
                coordinator.item(at: source, willMoveTo: destination)
                try FileManager.default.moveItem(at: source, to: destination)
                coordinator.item(at: source, didMoveTo: destination)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    private static func coordinatedDelete(_ url: URL, _ delete: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var deleteError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { url in
            do { try delete(url) } catch { deleteError = error }
        }
        if let error = coordinationError ?? deleteError { throw error }
    }

    /// `name` in `folder`, or `name 1`, `name 2` and so on before the extension when it's taken. A folder's
    /// name has no extension.
    private static func freeURL(for name: String, in folder: URL, isFolder: Bool = false) -> URL {
        let base = isFolder ? name : (name as NSString).deletingPathExtension
        let ext = isFolder ? "" : (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: "\(base) \(counter)" + (ext.isEmpty ? "" : ".\(ext)"))
            counter += 1
        }
        return candidate
    }

    /// The vault path of the file or folder at `url`, as for a file dropped from the Finder. Nil when it isn't
    /// inside the vault. A folder's URL can end in a slash, as one restored from a bookmark does, so this compares
    /// path components rather than strings.
    ///
    /// A file in a linked folder keeps its path through the link, which resolving the links would lose, so the
    /// path as given is tried first. Resolving still finds a file named through another path to the vault, as
    /// `/tmp` is for `/private/tmp`.
    public static func vaultPath(of url: URL, inVault root: URL) -> String? {
        let url = url.standardizedFileURL
        let root = root.standardizedFileURL
        return relativePath(of: url, to: root)
            ?? relativePath(of: url, to: root.resolvingSymlinksInPath())
            ?? relativePath(of: url.resolvingSymlinksInPath(), to: root.resolvingSymlinksInPath())
    }

    private static func relativePath(of url: URL, to root: URL) -> String? {
        let rootComponents = root.pathComponents
        let components = url.pathComponents
        guard components.count > rootComponents.count, components.starts(with: rootComponents) else { return nil }
        return components.dropFirst(rootComponents.count).joined(separator: "/")
    }

    /// Everything before the last slash, or `""` for an item in the vault folder.
    static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }
}
