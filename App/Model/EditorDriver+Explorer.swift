#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let explorerSteps: Set = [
        "explorer", "sort", "filter", "expandall", "collapseall", "reveal", "autoreveal",
        "newnote", "newcanvas", "newbase", "duplicate", "copypath", "searchfolder", "setting", "viewstate",
    ]

    /// Steps for the file explorer, its menus and the Settings window, through the same `VaultModel` methods.
    ///
    /// `explorer` prints the sidebar's rows as they show, folders open or not. `sort=ORDER` (an
    /// `ExplorerSortOrder` raw value, like `byModifiedTime`), `filter=TEXT`, `expandall`, `collapseall`, `reveal`
    /// (View › Reveal in Sidebar) and `autoreveal=1` or `0` change them, then print them the same way. The last
    /// reveal prints as `PATH#SERIAL`, with `@center` when it centers the row rather than scrolling only as far as
    /// the row needs, as auto-reveal does. `cancollapse` says whether Collapse All Folders is enabled, filtered
    /// or not.
    ///
    /// `newnote` runs File › New Note, `newnote=FOLDER` a folder's New Note, and `newcanvas` and `newbase` with or
    /// without a folder do the same for canvases and bases. `duplicate=PATH` runs Duplicate. Each prints
    /// `drive=newfile` with what opens and whether the rename popover shows. `copypath=PATH` copies the path from
    /// the vault folder and `copypath=PATH>root` from the system root, and both print what the pasteboard holds.
    /// `searchfolder=PATH` prints the query Search in Folder types.
    ///
    /// `setting=KEY>VALUE` changes an `app.json` setting the way the Settings window does, in the vault's own
    /// file: `readableLineLength`, `strictLineBreaks`, `spellcheck`, `livePreview`, `showUnsupportedFiles` and
    /// `autoConvertHtml` take `true` or `false`, `defaultViewMode` takes `source` or `preview`, `newFileLocation`
    /// takes `root`, `current` or `folder`, `newFileFolderPath` and `attachmentFolderPath` a folder, and
    /// `propertiesInDocument` takes `visible`, `hidden` or `source`.
    /// `viewstate` prints how the open note shows: its mode, source or not, whether the editor checks spelling and
    /// how wide its side inset is.
    static func driveExplorer(_ command: String, _ argument: String) async -> Bool {
        guard let vault else {
            print("drive=error no vault")
            return false
        }
        let parts = argument.split(separator: ">", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let (path, rest) = (parts[0], parts.count > 1 ? parts[1] : "")
        switch command {
        case "explorer":
            break
        case "sort":
            guard let order = ExplorerSortOrder(rawValue: argument) else {
                print("drive=error no sort order: \(argument)")
                return false
            }
            vault.sortOrder = order
            // Sorting by date waits for the index's dates.
            try? await Task.sleep(for: .milliseconds(600))
        case "filter":
            vault.explorerFilter = argument
        case "expandall":
            vault.expandAllFolders()
        case "collapseall":
            vault.collapseAllFolders()
        case "reveal":
            vault.revealActiveFile()
        case "autoreveal":
            vault.autoRevealsActiveFile = argument == "1"
        case "newnote", "newcanvas", "newbase", "duplicate":
            return await createFile(command, argument, in: vault)
        case "copypath":
            guard let item = vault.tree.item(atPath: path) else {
                print("drive=error no file: \(path)")
                return false
            }
            vault.copyPath(of: item, fromSystemRoot: rest == "root")
            print("drive=copypath \(NSPasteboard.general.string(forType: .string) ?? "none")")
            return true
        case "searchfolder":
            guard let item = vault.tree.item(atPath: argument), item.kind == .folder else {
                print("drive=error no folder: \(argument)")
                return false
            }
            vault.searchInFolder(item)
            print("drive=searchfolder \(vault.searchRequest ?? "none")")
            return true
        case "setting":
            guard changeSetting(path, to: rest, in: vault) else {
                print("drive=error can't set \(path) to \(rest)")
                return false
            }
            // The editors pick the change up on the next update.
            try? await Task.sleep(for: .milliseconds(300))
            let app = vault.config.app
            print("drive=settings readableLineLength=\(app.readableLineLength) strictLineBreaks=\(app.strictLineBreaks) spellcheck=\(app.spellcheck) livePreview=\(app.livePreview) defaultViewMode=\(app.defaultViewMode.rawValue) showUnsupportedFiles=\(app.showUnsupportedFiles) autoConvertHtml=\(app.autoConvertHtml) newFileLocation=\(app.newFileLocation.rawValue) newFileFolderPath=\(app.newFileFolderPath) error=\(vault.settingsError ?? "none")")
            return true
        case "viewstate":
            printViewState(vault)
            return true
        default:
            return false
        }
        try? await Task.sleep(for: .milliseconds(200))
        printExplorer(vault)
        return true
    }

    private static func createFile(_ command: String, _ argument: String, in vault: VaultModel) async -> Bool {
        switch command {
        case "newnote" where argument.isEmpty: vault.createNote()
        case "newnote": vault.createNote(inFolder: argument)
        case "newcanvas": vault.createCanvas(inFolder: argument.isEmpty ? nil : argument)
        case "newbase": vault.createBase(inFolder: argument.isEmpty ? nil : argument)
        default:
            guard let item = vault.tree.item(atPath: argument) else {
                print("drive=error no file: \(argument)")
                return false
            }
            vault.duplicate(item)
        }
        try? await Task.sleep(for: .milliseconds(400))
        print("drive=newfile selection=\(vault.selection ?? "none") renaming=\(vault.isRenamingTitle) mode=\(vault.mode) source=\(vault.showsMarkdownSource) error=\(vault.errorMessage ?? "none")")
        return true
    }

    private static func changeSetting(_ key: String, to value: String, in vault: VaultModel) -> Bool {
        let flags: [String: WritableKeyPath<AppSettings, Bool>] = [
            "readableLineLength": \.readableLineLength, "strictLineBreaks": \.strictLineBreaks, "spellcheck": \.spellcheck,
            "livePreview": \.livePreview, "showUnsupportedFiles": \.showUnsupportedFiles, "autoConvertHtml": \.autoConvertHtml,
        ]
        if let flag = flags[key], let on = Bool(value) {
            vault.changeSettings { $0[keyPath: flag] = on }
        } else if key == "defaultViewMode", let mode = AppSettings.ViewMode(rawValue: value) {
            vault.changeSettings { $0.defaultViewMode = mode }
        } else if key == "newFileLocation", let location = AppSettings.NewFileLocation(rawValue: value) {
            vault.changeSettings { $0.newFileLocation = location }
        } else if key == "newFileFolderPath" {
            vault.changeSettings { $0.newFileFolderPath = value }
        } else if key == "attachmentFolderPath" {
            vault.changeSettings { $0.attachmentFolderPath = value }
        } else if key == "propertiesInDocument", let display = AppSettings.PropertiesInDocument(rawValue: value) {
            vault.changeSettings { $0.propertiesInDocument = display }
            // The open note reads it again only on the index's next pass, which a change to app.json doesn't start,
            // so this reads it now.
            properties?.settings.readFiles()
        } else {
            return false
        }
        return true
    }

    private static func printExplorer(_ vault: VaultModel) {
        func rows(_ items: [VaultItem], depth: Int) -> [String] {
            items.flatMap { item -> [String] in
                let row = String(repeating: "  ", count: depth) + item.name + (item.kind == .folder ? "/" : "")
                guard item.kind == .folder, vault.showsFolderOpen(item.path) else {
                    return [row]
                }
                return [row] + rows(item.children ?? [], depth: depth + 1)
            }
        }
        let tree = vault.explorerFilter.isEmpty ? vault.explorerTree : FileExplorer.filtered(vault.explorerTree, matching: vault.explorerFilter)
        let reveal = vault.sidebarReveal.map { "\($0.path)#\($0.serial)\($0.centersRow ? "@center" : "")" } ?? "none"
        print("drive=explorer sort=\(vault.sortOrder.rawValue) filter=\(vault.explorerFilter) autoreveal=\(vault.autoRevealsActiveFile) reveal=\(reveal) cancollapse=\(vault.canCollapseFolders) rows=\(rows(tree, depth: 0))")
    }

    private static func printViewState(_ vault: VaultModel) {
        func textViews(in view: NSView) -> [NSTextView] {
            ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap(textViews)
        }
        // The visual editor or the source editor, whichever shows: the widest editable text view in the window.
        let window = NSApp.windows.first { $0.isVisible && $0.contentView.map(textViews)?.isEmpty == false }
        let editor = (window?.contentView).map(textViews)?
            .filter { $0.isEditable && !$0.isFieldEditor }
            .max { $0.bounds.width < $1.bounds.width }
        let spellcheck = editor.map { "\($0.isContinuousSpellCheckingEnabled)" } ?? "none"
        let inset = editor.map { "\(Int($0.textContainerInset.width))" } ?? "none"
        print("drive=viewstate open=\(vault.openNote?.item.path ?? "none") mode=\(vault.mode) source=\(vault.showsMarkdownSource) spellcheck=\(spellcheck) inset=\(inset) width=\(Int(editor?.bounds.width ?? 0))")
    }
}
#endif
