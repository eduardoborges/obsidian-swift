#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for embeds in reading view, which need no editor. `embed=NAME` opens the file of the first
    /// wikilink embed in the open note that names `NAME`, the way a click on it does. `replace=SOURCE>TARGET`
    /// copies one vault file over another, so an embedded image can be seen loading its new version. `embeds`
    /// prints the files File › Embedded Files lists for the open note, one `drive=embedded` line each.
    /// `embedsmenu` prints what that menu shows in the menu bar right now, one `drive=menu` line per item, which in
    /// the editor comes from the editor's own list. `menuitem=TITLE` prints whether the menu bar item with that title,
    /// such as `Edit Embed Link`, is enabled.
    static func driveEmbeds(_ command: String, _ argument: String) -> Bool {
        if command == "menuitem" {
            func find(in menu: NSMenu) -> NSMenuItem? {
                menu.items.lazy.compactMap { $0.title == argument ? $0 : $0.submenu.flatMap(find) }.first
            }
            refreshMenuBar()
            guard let menu = NSApp.mainMenu, let item = find(in: menu) else {
                print("drive=error no menu item: \(argument)")
                return false
            }
            item.menu?.update()
            print("drive=menuitem \(argument) \(item.isEnabled ? "enabled" : "disabled")")
            return true
        }
        if command == "embedsmenu" {
            let menu = NSApp.mainMenu?.items.lazy.compactMap(\.submenu).first { $0.item(withTitle: "Embedded Files") != nil }
            guard let item = menu?.item(withTitle: "Embedded Files") else {
                print("drive=error no Embedded Files menu")
                return false
            }
            item.submenu?.update()
            let titles = item.submenu?.items.map(\.title) ?? []
            print("drive=menu \(item.isEnabled ? "enabled" : "disabled") \(titles.count)")
            for title in titles {
                print("drive=menu \(title)")
            }
            return true
        }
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
        case "embeds":
            guard let note = vault.openNote else {
                print("drive=error no note")
                return false
            }
            let context = BlockContext(resolver: vault.resolver, notePath: note.item.path, vault: vault)
            for item in EmbeddedFiles(blocks: ReadingModel.blocks(for: note.text), context: context).items {
                print("drive=embedded \(item.title)")
            }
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
