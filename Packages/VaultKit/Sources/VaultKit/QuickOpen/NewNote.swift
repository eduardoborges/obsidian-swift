import Foundation

/// Where new notes go, as set under Files and links in Obsidian's settings, which it keeps in
/// `.obsidian/app.json`.
public enum NewNoteLocation: Equatable, Sendable {
    case vaultFolder
    /// The folder of the file that is open.
    case currentFolder
    /// A folder path relative to the vault, such as `Inbox`.
    case folder(String)

    /// Reads the vault's settings. A vault without them, or with a setting this doesn't know, puts notes in
    /// the vault folder.
    public init(vault: URL) {
        let settings = vault.appending(path: ".obsidian/app.json")
        self = (try? Data(contentsOf: settings)).map(Self.init(settings:)) ?? .vaultFolder
    }

    /// `settings` is the contents of `app.json`.
    public init(settings: Data) {
        let json = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any] ?? [:]
        switch json["newFileLocation"] as? String {
        case "current":
            self = .currentFolder
        case "folder":
            let path = (json["newFileFolderPath"] as? String ?? "")
                .split(separator: "/", omittingEmptySubsequences: true)
                .joined(separator: "/")
            self = path.isEmpty ? .vaultFolder : .folder(path)
        default:
            self = .vaultFolder
        }
    }

    /// The folder for a new note, relative to the vault, or `""` for the vault folder. `currentFile` is the
    /// path of the open file. When the setting's folder doesn't exist, or no file is open, the note goes in
    /// the vault folder.
    public func folder(currentFile: String?, in tree: [VaultItem]) -> String {
        switch self {
        case .vaultFolder:
            return ""
        case .currentFolder:
            return currentFile.map { $0.split(separator: "/").dropLast().joined(separator: "/") } ?? ""
        case .folder(let path):
            return tree.item(atPath: path)?.kind == .folder ? path : ""
        }
    }
}

/// A name typed for a new note, such as `Nova ideia`, or `Projetos/Nova ideia` to pick its folder too.
public struct NewNoteName: Hashable, Sendable {
    /// The folders from the vault folder, if the name gives any, then the note's name without `.md`.
    public let components: [String]

    public var name: String { components.last! }

    public init(_ typed: String) throws(NewNoteNameError) {
        var components = typed.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let last = components.last?.lowercased() {
            if last.hasSuffix(".md") {
                components[components.count - 1] = String(components[components.count - 1].dropLast(3))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if last.hasSuffix(".base") {
                throw .baseExtension
            }
        }

        if components.count == 1, components[0].isEmpty {
            throw .empty
        }
        for component in components {
            if component.isEmpty || component == "." || component == ".." {
                throw .emptyFolder
            }
            if component.hasPrefix(".") {
                throw .startsWithDot
            }
            if let reserved = component.first(where: Self.reservedCharacters.contains) {
                throw .reservedCharacter(reserved)
            }
            // Only Cc, since emoji join their parts with characters from Cf.
            if component.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                throw .controlCharacter
            }
        }
        self.components = components
    }

    /// The note's path relative to the vault. A name that gives its folders starts from the vault folder,
    /// as a link does. Otherwise the note goes in `folder`.
    public func path(in folder: String) -> String {
        let file = components.joined(separator: "/") + ".md"
        return components.count > 1 || folder.isEmpty ? file : "\(folder)/\(file)"
    }

    /// The characters Obsidian refuses in a file name, because Windows can't store them.
    static let reservedCharacters: Set<Character> = ["*", "\"", "\\", "<", ">", ":", "|", "?"]
}

public enum NewNoteNameError: Error, Equatable, LocalizedError {
    case empty
    /// Such as `a//b` or `../b`.
    case emptyFolder
    /// The vault hides files and folders whose names start with a dot.
    case startsWithDot
    case reservedCharacter(Character)
    /// A tab or line break, as pasted text can bring.
    case controlCharacter
    /// Such as `Leituras.base`, which would make `Leituras.base.md`.
    case baseExtension

    public var errorDescription: String? {
        switch self {
        case .empty: "A note needs a name."
        case .emptyFolder: "A folder in the name is empty or “..”."
        case .startsWithDot: "A name that starts with “.” would hide the note."
        case .reservedCharacter(let character): "A note’s name can’t contain “\(character)”."
        case .controlCharacter: "A note’s name can’t contain a tab or a line break."
        case .baseExtension: "A name ending in “.base” is for a base, not a note."
        }
    }
}

extension NoteStore {
    /// Creates an empty note at `url`, and any folders it needs. Throws when a file is already there.
    public static func createNote(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url, options: .withoutOverwriting)
    }
}
