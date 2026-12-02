#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let explorerSteps: Set = [
        "explorer", "sort", "filter", "expandall", "collapseall", "reveal", "autoreveal",
        "newnote", "newcanvas", "newbase", "duplicate", "copypath", "searchfolder", "setting", "openingfile", "viewstate",
        "rows", "cmdclick", "rowpick", "rowmenu", "dragrows", "filemenu",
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
    /// takes `root`, `current` or `folder`, `newFileFolderPath` and `attachmentFolderPath` a folder,
    /// `propertiesInDocument` takes `visible`, `hidden` or `source`, and `openBehavior` takes what Default file to
    /// open writes, like `new` or `file:Leituras/Duna.md`, through the picker's own method. `openingfile` shows the
    /// list File to open picks from, in the Settings window.
    /// `viewstate` prints how the open note shows: its mode, source or not, whether the editor checks spelling and
    /// how wide its side inset is.
    ///
    /// `rows` prints the open file, the rows picked together and the rows the list shows selected. `cmdclick=PATH`
    /// ⌘-clicks a row, the only click that reaches the list under scripts/snapshot.sh. `rowpick=PATH` picks a row
    /// through the list, as a plain click ends up doing, and `rowpick=PATH>opt` as a ⌥-click does. `key=shift+down`
    /// and `key=shift+up` add the next row and `key=escape` lets go of the picked rows, once a `cmdclick` gave the
    /// list the keyboard. `rowmenu=PATH` prints the menu a right click on the row shows, and `rowmenu=PATH>TITLE`
    /// runs one of its items. `dragrows=PATH>FOLDER` drops on `FOLDER` what dragging the row carries, every picked
    /// row when it's one of them. Each prints `drive=rows …` afterwards. `filemenu` prints the File menu's items and
    /// their shortcuts, and `filemenu=TITLE` runs one of them, as choosing it in the menu bar does.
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
            print("drive=settings readableLineLength=\(app.readableLineLength) strictLineBreaks=\(app.strictLineBreaks) spellcheck=\(app.spellcheck) livePreview=\(app.livePreview) defaultViewMode=\(app.defaultViewMode.rawValue) showUnsupportedFiles=\(app.showUnsupportedFiles) autoConvertHtml=\(app.autoConvertHtml) newFileLocation=\(app.newFileLocation.rawValue) newFileFolderPath=\(app.newFileFolderPath) openBehavior=\(app.openBehavior) opens=\(vault.config.openingBehavior.setting) autorun=\(vault.config.dailyNotes.autorun) error=\(vault.settingsError ?? "none")")
            return true
        case "openingfile":
            vault.isChoosingOpeningFile = true
            try? await Task.sleep(for: .milliseconds(500))
            print("drive=openingfile showing=\(vault.isChoosingOpeningFile)")
            return true
        case "viewstate":
            printViewState(vault)
            return true
        case "rows":
            printRows(vault)
            return true
        case "cmdclick":
            guard await commandClickRow(argument, in: vault) else { return false }
            printRows(vault)
            return true
        case "rowpick":
            guard await pickRow(path, holdingOption: rest == "opt", in: vault) else { return false }
            printRows(vault)
            return true
        case "rowmenu":
            return await showRowMenu(path, choosing: rest, in: vault)
        case "dragrows":
            return await dragRows(path, toFolder: rest, in: vault)
        case "filemenu":
            return await showFileMenu(choosing: argument, in: vault)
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
        } else if key == "openBehavior" {
            vault.changeOpeningBehavior(to: value)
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

    /// The sidebar's list: the outline view furthest left in the window.
    private static func sidebarOutline() -> NSOutlineView? {
        func outlines(in view: NSView) -> [NSOutlineView] {
            ((view as? NSOutlineView).map { [$0] } ?? []) + view.subviews.flatMap(outlines)
        }
        let window = NSApp.windows.first(where: \.isVisible)
        return (window?.contentView).map(outlines)?.min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// The paths of the rows the sidebar shows, in order. The list's first row is the vault's name above them.
    private static func shownPaths(_ vault: VaultModel) -> [String] {
        func rows(_ items: [VaultItem]) -> [String] {
            items.flatMap { item in
                [item.path] + (item.kind == .folder && vault.showsFolderOpen(item.path) ? rows(item.children ?? []) : [])
            }
        }
        return rows(vault.isFilteringExplorer ? FileExplorer.filtered(vault.explorerTree, matching: vault.explorerFilter) : vault.explorerTree)
    }

    /// ⌘-clicks the row of `path` through the event queue. The window is never key under scripts/snapshot.sh, and
    /// AppKit takes any other click there as the one that activates the window, so only a ⌘-click reaches the list.
    private static func commandClickRow(_ path: String, in vault: VaultModel) async -> Bool {
        guard let outline = sidebarOutline(), let window = outline.window,
              let location = await rowLocation(path, in: outline, vault: vault) else {
            print("drive=error no row: \(path)")
            return false
        }
        // The list takes the keyboard, as after a click, for `key=` steps.
        window.makeFirstResponder(outline)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        return true
    }

    /// The location in the window of the row of `path`, scrolled into view.
    private static func rowLocation(_ path: String, in outline: NSOutlineView, vault: VaultModel) async -> NSPoint? {
        guard let index = shownPaths(vault).firstIndex(of: path) else { return nil }
        outline.scrollRowToVisible(index + 1)
        try? await Task.sleep(for: .milliseconds(200))
        let rect = outline.rect(ofRow: index + 1)
        return outline.convert(NSPoint(x: rect.minX + 60, y: rect.midY), to: nil)
    }

    /// Picks the row of `path` the way the list does at the end of a plain click, through the list's own selection,
    /// since a posted plain click doesn't reach it (see `commandClickRow`). `holdingOption` first makes a ⌥-click's
    /// release the current event, as it is when the list picks the row.
    private static func pickRow(_ path: String, holdingOption: Bool, in vault: VaultModel) async -> Bool {
        guard let outline = sidebarOutline(), let window = outline.window,
              let location = await rowLocation(path, in: outline, vault: vault),
              let index = shownPaths(vault).firstIndex(of: path) else {
            print("drive=error no row: \(path)")
            return false
        }
        if holdingOption, let release = NSEvent.mouseEvent(
            with: .leftMouseUp, location: location, modifierFlags: .option, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) {
            NSApp.postEvent(release, atStart: true)
            _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
        }
        outline.selectRowIndexes([index + 1], byExtendingSelection: false)
        try? await Task.sleep(for: .milliseconds(500))
        return true
    }

    /// Builds the menu a right click on the row of `path` shows, without showing it, and prints its items. With a
    /// `title`, runs that item as a click on it does.
    private static func showRowMenu(_ path: String, choosing title: String, in vault: VaultModel) async -> Bool {
        guard let outline = sidebarOutline(), let window = outline.window,
              let location = await rowLocation(path, in: outline, vault: vault),
              let event = NSEvent.mouseEvent(
                  with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
              ),
              let menu = outline.menu(for: event) else {
            print("drive=error no menu for row: \(path)")
            return false
        }
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        let items = menu.items.map { $0.isSeparatorItem ? "-" : $0.title + ($0.isEnabled ? "" : " (off)") }
        print("drive=rowmenu \(path) items=\(items)")
        guard !title.isEmpty else { return true }
        guard !leavesTheApp(title) else {
            print("drive=error not run in a test: \(title)")
            return false
        }
        guard let index = menu.items.firstIndex(where: { $0.title == title && $0.isEnabled }) else {
            print("drive=error no menu item: \(title)")
            return false
        }
        menu.performActionForItem(at: index)
        try? await Task.sleep(for: .milliseconds(800))
        printRows(vault)
        return true
    }

    /// Menu items that write to the general pasteboard or open another app, which a test run must leave alone.
    private static func leavesTheApp(_ title: String) -> Bool {
        title.hasPrefix("Copy") || ["Show in Finder", "Open in Default App"].contains(title)
    }

    /// Prints the File menu as the menu bar would show it now, with `(off)` after each disabled item. With a `title`,
    /// runs that item.
    private static func showFileMenu(choosing title: String, in vault: VaultModel) async -> Bool {
        refreshMenuBar()
        guard let menu = NSApp.mainMenu?.item(withTitle: "File")?.submenu else {
            print("drive=error no File menu")
            return false
        }
        menu.update()
        func shortcut(of item: NSMenuItem) -> String {
            guard !item.keyEquivalent.isEmpty else { return "" }
            let mask = item.keyEquivalentModifierMask
            let modifiers = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { mask.contains($0.0) }.map(\.1).joined()
            let scalar = item.keyEquivalent.unicodeScalars.first?.value ?? 0
            let key = switch scalar {
            case 0x8, 0x7F: "⌫"
            case UInt32(NSF1FunctionKey)...UInt32(NSF35FunctionKey): "F\(scalar - UInt32(NSF1FunctionKey) + 1)"
            default: item.keyEquivalent.uppercased()
            }
            return " " + modifiers + key
        }
        func describe(_ item: NSMenuItem) -> String {
            guard !item.isSeparatorItem else { return "-" }
            let submenu = item.submenu.map { " › " + $0.items.map(describe).joined(separator: ", ") } ?? ""
            return item.title + shortcut(of: item) + (item.isEnabled ? "" : " (off)") + submenu
        }
        let items = menu.items.filter { !$0.isHidden }.map(describe)
        print("drive=filemenu items=\(items)")
        guard !title.isEmpty else { return true }
        guard !leavesTheApp(title) else {
            print("drive=error not run in a test: \(title)")
            return false
        }
        guard let index = menu.items.firstIndex(where: { $0.title == title && $0.isEnabled }) else {
            print("drive=error no menu item: \(title)")
            return false
        }
        menu.performActionForItem(at: index)
        try? await Task.sleep(for: .milliseconds(800))
        printRows(vault)
        return true
    }

    /// Drops on `folder` what a drag of the row of `path` carries: the list hands AppKit one pasteboard item per row,
    /// for every picked row when the dragged row is one of them, as AppKit's tables drag them. The items go through
    /// the driver's own pasteboard, and the drop takes the file URLs they hold, as a folder row does.
    private static func dragRows(_ path: String, toFolder folder: String, in vault: VaultModel) async -> Bool {
        guard let outline = sidebarOutline(), let root = vault.root, let index = shownPaths(vault).firstIndex(of: path) else {
            print("drive=error no row: \(path)")
            return false
        }
        let row = index + 1
        let rows = outline.isRowSelected(row) ? outline.selectedRowIndexes : [row]
        let writers = rows.compactMap(outline.item(atRow:)).compactMap { outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: $0) }
        let pasteboard = NSPasteboard(name: .init("obsidian-swift-test-drag"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects(writers)
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let texts = pasteboard.pasteboardItems?.compactMap { $0.string(forType: .string) } ?? []
        print("drive=dragrows rows=\(rows.count) files=\(urls.compactMap { FileOperations.vaultPath(of: $0, inVault: root) }) texts=\(texts)")
        print("drive=drop accepted=\(vault.moveDropped(urls, toFolder: folder))")
        try? await Task.sleep(for: .milliseconds(800))
        printRows(vault)
        return true
    }

    /// The open file, the rows picked together, and the rows the list shows selected.
    private static func printRows(_ vault: VaultModel) {
        let shown = shownPaths(vault)
        let listed = sidebarOutline().map { outline in
            outline.selectedRowIndexes.map { $0 == 0 ? "header" : (shown.indices.contains($0 - 1) ? shown[$0 - 1] : "row \($0)") }
        } ?? []
        print("drive=rows selection=\(vault.selection ?? "none") open=\(vault.openNote?.item.path ?? "none") picked=\(vault.pickedItems.map(\.path)) listed=\(listed)")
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
