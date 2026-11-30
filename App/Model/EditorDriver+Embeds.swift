#if DEBUG
import Foundation
import VaultKit

extension EditorDriver {
    /// Steps for embeds in reading view, which need no editor. `embed=NAME` opens the file of the first
    /// wikilink embed in the open note that names `NAME`, the way a click on it does. `replace=SOURCE>TARGET`
    /// copies one vault file over another, so an embedded image can be seen loading its new version.
    static func driveEmbeds(_ command: String, _ argument: String) -> Bool {
        guard let vault, let root = vault.root else {
            print("drive=error no vault")
            return false
        }
        switch command {
        case "embed":
            guard let note = vault.openNote else {
                print("drive=error no note")
                return false
            }
            let embed = InlineScanner.matches(in: note.text).lazy.compactMap { match -> Embed? in
                guard case .wikiLink(let link) = match.kind, link.isEmbed,
                      link.target == argument || link.displayText == argument else { return nil }
                return Embed(link)
            }.first
            guard let embed, let file = vault.resolver.resolve(embed, from: note.item.path) else {
                print("drive=error no embed: \(argument)")
                return false
            }
            vault.openEmbedded(file, subpath: embed.subpath)
            print("drive=opened \(file.path)")
        case "replace":
            let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
            guard parts.count == 2, let data = try? Data(contentsOf: root.appending(path: parts[0])) else {
                print("drive=error can't read: \(argument)")
                return false
            }
            do {
                try data.write(to: root.appending(path: parts[1]))
                print("drive=replaced \(parts[1])")
            } catch {
                print("drive=error \(error.localizedDescription)")
                return false
            }
        default:
            return false
        }
        return true
    }
}
#endif
