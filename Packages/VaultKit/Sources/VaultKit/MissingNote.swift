import Foundation

/// Where a note goes when a click on a link to a file that doesn't exist creates it, as in Obsidian.
public enum MissingNote {
    public enum Problem: Error, Equatable {
        /// The link names another kind of file, such as `foto.png` or `Leituras.base`, which a click doesn't
        /// create. The extension as written.
        case notANote(extension: String)
        case invalidName(NewNoteNameError)
    }

    /// The vault path of the note that a click on `target`, in the note at `sourcePath`, creates. A target with
    /// folders puts the note in them, from the vault folder, or from the source note's folder after `./` or
    /// `../`. A bare name goes where `location` puts new notes. Help: "If the link points to a note that
    /// doesn't exist yet, Obsidian creates the note at that folder path instead of using your default location
    /// for new notes."
    public static func path(
        forLinkTarget target: String,
        from sourcePath: String?,
        location: NewNoteLocation,
        in tree: [VaultItem]
    ) throws(Problem) -> String {
        var target = target.trimmingCharacters(in: .whitespaces)
        // Set when the target says where the note goes, even when that's the vault folder.
        var givesFolder = target.contains("/")
        if target.hasPrefix("./") || target.hasPrefix("../") {
            target = path(target, relativeTo: sourcePath.map(folder(of:)) ?? "")
        } else if target.hasPrefix("/") {
            target = String(target.drop { $0 == "/" })
        }
        givesFolder = givesFolder || target.contains("/")

        if let ext = fileExtension(of: target) {
            throw .notANote(extension: ext)
        }
        let name: NewNoteName
        do {
            // Obsidian on macOS creates `Por quê?.md` from a link, so only its Mac list counts here.
            name = try NewNoteName(target, forbidding: NewNoteName.reservedCharactersOnMac)
        } catch {
            throw .invalidName(error)
        }
        guard !givesFolder else { return name.components.joined(separator: "/") + ".md" }
        return name.path(in: location.folder(currentFile: sourcePath, in: tree))
    }

    /// The extension of the target's file name, other than `.md`. Only letters and digits with at least one
    /// letter count, so `Versão 1.16` and `Dr. Silva` are names of notes.
    static func fileExtension(of target: String) -> String? {
        let name = target.split(separator: "/").last ?? ""
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = name[name.index(after: dot)...]
        guard !ext.isEmpty, ext.lowercased() != "md",
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              ext.contains(where: \.isLetter) else { return nil }
        return String(ext)
    }

    /// Reads the leading `./` and `../` steps from `folder`, stopping at the vault folder, as links do.
    private static func path(_ target: String, relativeTo folder: String) -> String {
        var components = target.split(separator: "/", omittingEmptySubsequences: false)[...]
        var base = folder.split(separator: "/")
        while let step = components.first, step == "." || step == ".." {
            if step == "..", !base.isEmpty {
                base.removeLast()
            }
            components.removeFirst()
        }
        return (base + components).joined(separator: "/")
    }

    private static func folder(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }
}
