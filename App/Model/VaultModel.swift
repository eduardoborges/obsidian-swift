import AppKit
import Observation
import VaultKit

enum NoteMode: Hashable {
    case editing, reading
}

/// Where a note shows once a link opens it: at a heading or block, or at its top.
struct NoteAnchor: Equatable {
    let path: String
    /// Nil for the top of the note.
    let subpath: LinkSubpath?
    /// The zero-based line a heading of `subpath` starts on, set by the outline. It tells apart two headings with the
    /// same path, which `subpath` alone can't.
    var line: Int?
    /// Whether the editor takes the keyboard there. The outline keeps it while the arrow keys move through headings.
    var takesFocus = true
    /// Where Back or Forward returns to in the note, which wins over `subpath`.
    var place: NotePlace?
}

/// Text to select in a note once it shows, like a mention picked in the backlinks inspector.
struct NoteSelection: Equatable {
    let path: String
    /// In UTF-16 units, the way `NSTextView` counts.
    let range: NSRange
    /// Zero-based. Reading view scrolls to the block that holds it.
    let line: Int
}

/// A card for a canvas to select and move into view, as when a search result or a backlink opens the canvas.
struct CanvasCardFocus: Equatable {
    let path: String
    /// The card's id.
    let card: String
    /// Zero-based, in a text card's Markdown, which scrolls there.
    let line: Int?
}

@Observable
final class VaultModel {
    private(set) var root: URL?
    private(set) var tree: [VaultItem] = []
    private(set) var resolver = LinkResolver(tree: [])
    private(set) var openNote: NoteSession? {
        didSet { if openNote !== oldValue { dropKeptUndoSteps() } }
    }
    private(set) var openBase: BaseDocument?
    /// The canvas on screen, whose edits go to disk before a rename or move plans its link update.
    @ObservationIgnored weak var openCanvas: CanvasViewer?
    /// Reading view's find, while reading view is on screen, for Edit › Find.
    @ObservationIgnored weak var readingFinder: ReadingFinder?
    /// Every file's base record, links, tags, headings and text, kept current as files change.
    @ObservationIgnored private(set) var index = VaultIndex()
    /// Goes up each time the index sees a file change, so an open base can show the new values.
    private(set) var indexGeneration = 0
    /// The files opened last in this vault, kept for it between launches.
    private(set) var recentFiles = RecentFiles()
    /// Where Go › Back and Forward lead. The app has one window, so this is the window's history.
    var history = NavigationHistory()
    /// The vault's Obsidian settings, read when it opens and each time the app becomes active, so menus don't
    /// read files to decide what they show.
    private(set) var config = VaultConfig()
    /// Appearance › Font size, which Obsidian keeps on each device rather than in the vault (see `FontSize`).
    var fontSize = FontSize.standard {
        didSet { fontSizeStore?.save(fontSize) }
    }
    /// Saves `fontSize` for the next launch, for a vault the user opened. The window `Snapshot` sets up has none.
    @ObservationIgnored var fontSizeStore: FontSizeStore?
    /// View › Zoom In and Zoom Out's level for notes, which Obsidian keeps with each vault's window (see `ZoomLevel`).
    var zoomLevel = ZoomLevel.standard {
        didSet { zoomLevelStore?.save(zoomLevel) }
    }
    /// Saves `zoomLevel` for the next launch, as `fontSizeStore` does.
    @ObservationIgnored var zoomLevelStore: ZoomLevelStore?

    var mode: NoteMode = .editing {
        didSet {
            modeIsChosen = true
            saveWorkspace()
            if mode != oldValue { dropKeptUndoSteps() }
        }
    }
    /// Embedded bases whose Undo steps outlive their embed. See `keepUndoSteps(of:)`.
    @ObservationIgnored var basesKeepingUndoSteps: [BaseDocument] = []
    /// Edit the raw Markdown instead of the visual editor.
    var showsMarkdownSource = false
    /// Whether the last file shown was a note. A note that opens after anything else shows the way the vault's
    /// Default view for new tabs and Default editing mode say, as a note opened in a new tab does in Obsidian.
    @ObservationIgnored private var lastFileWasNote = false
    /// Set when `mode` is picked for the note about to open, like editing for a new note, so the default leaves
    /// it alone.
    @ObservationIgnored private var modeIsChosen = false
    /// Show the open base's YAML instead of its table. It's kept apart from `showsMarkdownSource`, so a base always
    /// opens as a table, whichever way notes show.
    var showsBaseSource = false
    /// The inspector, open or closed as it was at the last launch.
    var showsBacklinks = UserDefaults.standard.bool(forKey: "showsBacklinks") {
        didSet { UserDefaults.standard.set(showsBacklinks, forKey: "showsBacklinks") }
    }
    /// The pane the inspector shows, as it was at the last launch.
    var inspectorPane = UserDefaults.standard.string(forKey: "inspectorPane").flatMap(InspectorPane.init(rawValue:)) ?? .backlinks {
        didSet { UserDefaults.standard.set(inspectorPane.rawValue, forKey: "inspectorPane") }
    }
    var expandedFolders: Set<String> = [] {
        didSet {
            saveWorkspace()
            keepShownExplorerSelection()
        }
    }

    // MARK: File explorer

    /// How the sidebar orders each folder, kept for each vault with its workspace.
    var sortOrder = ExplorerSortOrder.alphabetical {
        didSet {
            guard sortOrder != oldValue else { return }
            arrangeExplorer()
            Task { await refreshFileDates() }
            saveWorkspace()
        }
    }
    /// Opens the folders around each file that opens and scrolls the sidebar to it. Off by default, as in Obsidian.
    var autoRevealsActiveFile = false {
        didSet { saveWorkspace() }
    }
    /// What the filter under the sidebar narrows the tree to: the paths that hold it, or with `-` first, the rest.
    var explorerFilter = "" {
        didSet {
            guard explorerFilter != oldValue else { return }
            foldersClosedWhileFiltering = []
            keepShownExplorerSelection()
        }
    }
    /// Folders closed by hand while the filter has text. Every folder shows open then, or its matches would hide,
    /// and `expandedFolders` stays as it was for when the filter clears.
    var foldersClosedWhileFiltering: Set<String> = [] {
        didSet { keepShownExplorerSelection() }
    }
    /// Set to put the keyboard in the sidebar's filter field.
    var isFocusingExplorerFilter = false
    /// The vault's tree as the sidebar shows it, in `sortOrder`.
    private(set) var explorerTree: [VaultItem] = []
    /// Every file's dates, while the sidebar sorts by them.
    private(set) var fileDates: [String: FileDates] = [:]
    /// The last request to scroll the sidebar to a row.
    var sidebarReveal: SidebarReveal?
    /// A new file whose view takes the keyboard once the rename popover under the title closes.
    @ObservationIgnored var focusAfterTitleRename: String?
    /// The path of a new note whose inline title takes the keyboard, with its name selected, once it appears.
    var pendingTitleFocus: String?
    /// The open note whose inline title File › Rename asked for. Cleared once the title answers.
    var pendingTitleRename: String?
    var isChoosingVault = false
    /// Shows Insert Template's list of templates.
    var isChoosingTemplate = false
    /// Shows the list Settings › File to open picks from.
    var isChoosingOpeningFile = false
    var isShowingQuickOpen = false
    /// The command palette while it shows.
    var commandPalette: CommandPalette?
    var errorMessage: String?
    /// Why a change in the Settings window didn't reach the vault, which the Settings window shows.
    var settingsError: String?
    /// Set when following `[[Note#Heading]]`, or a link to the note already open, and cleared once the editor or
    /// reading view scrolls there.
    var pendingAnchor: NoteAnchor?
    /// Cleared once the editor or reading view shows it.
    var pendingSelection: NoteSelection?
    /// Cleared once the canvas selects the card.
    var pendingCanvasCard: CanvasCardFocus?
    /// The path of a file whose view takes the keyboard once it appears, as after the quick switcher opens it:
    /// a note's editor, a note in reading view, a base's table or an attachment.
    var pendingFocus: String?
    /// Text for the sidebar's search field, as an `obsidian://search` link asks. The window takes it and clears it.
    var searchRequest: String?

    // MARK: File operations in progress

    /// The sidebar row whose name is being edited in place.
    var renamingPath: String?
    /// Shows the rename popover under the window's title.
    var isRenamingTitle = false
    /// The files and folders that Move To… picks a folder for.
    var moveRequest: MoveRequest?
    /// Waits for the user to confirm a deletion.
    var pendingDeletion: PendingDeletion?
    /// Links a rename or move broke, waiting for the user to say whether to update them.
    var pendingLinkUpdate: PendingLinkUpdate?

    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var indexing: Task<Void, Never>?
    @ObservationIgnored private var needsIndexing = false
    @ObservationIgnored private var needsRescan = false
    /// Only a rescan at activation says when it fails. A folder that can't be read would otherwise bring the
    /// same alert back after every file change.
    @ObservationIgnored private var reportsScanError = false
    /// Counts tree updates, so a background scan that finishes after a newer one is dropped.
    @ObservationIgnored private var treeSerial = 0
    /// True while Back or Forward opens a file, which the history already knows about.
    @ObservationIgnored var isMovingThroughHistory = false
    /// True while the selection follows the open note to the path a move gave it, which keeps the note open.
    @ObservationIgnored private var followsMove = false
    /// Whether changes to what the window shows are stored for the next launch. Off until the stored ones are
    /// back, so opening a vault doesn't overwrite them with an empty window.
    @ObservationIgnored var keepsWorkspace = false
    /// Whether the open vault's folder could be read when it opened. An empty vault counts.
    @ObservationIgnored private(set) var hasReadVault = false
    /// Links that arrived before the vault opened at launch, run once it has.
    @ObservationIgnored var waitingLinks: [URL]? = []
    #if DEBUG
    /// How many times `reloadTree` scanned the vault on the main thread, for `drive=files`.
    @ObservationIgnored private(set) var mainThreadScans = 0
    /// Set by `OS_KEEP_FOLDS`, so a snapshot run reads and keeps the folds this Mac stores.
    @ObservationIgnored var keepsFoldsInSnapshot = false
    #endif

    /// Whether notes read and keep the folds this Mac stores, as in a vault the user opened.
    var keepsFolds: Bool {
        #if DEBUG
        keepsWorkspace || keepsFoldsInSnapshot
        #else
        keepsWorkspace
        #endif
    }

    var selection: String? {
        didSet {
            guard selection != oldValue, !followsMove else { return }
            openSelection()
        }
    }

    /// Sidebar rows picked together with ⌘-click, ⇧-click or ⌥-click, as in Obsidian's file explorer. Delete, Move
    /// To…, a drag and the rows' context menu act on all of them, while the open file stays open. Empty while only
    /// one row is picked: then it's `selection`, the open item.
    var explorerSelection: Set<String> = []

    var selectedItem: VaultItem? {
        selection.flatMap { tree.item(atPath: $0) }
    }

    func start() {
        defer { runWaitingLinks() }
        #if DEBUG
        if Snapshot.configure(self) { return }
        #endif
        if let url = VaultBookmark.restore() {
            open(url)
            restoreAppearance()
            restoreWorkspace()
            runOpeningBehaviorAtLaunch()
        }
    }

    // MARK: Vault

    /// A folder the user picked, so its URL is security scoped.
    func openVault(at url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "Obsidian Swift can't access “\(url.lastPathComponent)”."
            return
        }
        do {
            try VaultBookmark.save(url)
        } catch {
            errorMessage = "The vault opened, but it won't reopen at launch: \(error.localizedDescription)"
        }
        open(url)
        restoreAppearance()
        restoreWorkspace()
        runOpeningBehavior()
    }

    func open(_ url: URL) {
        keepsWorkspace = false
        closeOpenNote()
        openNote = nil
        // The stream needs the folder's access, so it stops first.
        watcher?.stop()
        root?.stopAccessingSecurityScopedResource()

        root = url
        config = VaultConfig(vault: url)
        fontSizeStore = nil
        fontSize = FontSize.clamped(FontSize.written(inVault: url) ?? FontSize.standard)
        zoomLevelStore = nil
        zoomLevel = ZoomLevel.standard
        recentFiles = RecentFiles(storedFor: url)
        index = VaultIndex()
        selection = nil
        explorerSelection = []
        lastFileWasNote = false
        modeIsChosen = false
        expandedFolders = []
        sortOrder = .alphabetical
        autoRevealsActiveFile = false
        explorerFilter = ""
        history = NavigationHistory()
        // A vault that can't be read shows nothing, not the files of the one before.
        show([])
        hasReadVault = false
        reloadTree()
        watcher = VaultWatcher(root: url) { [weak self] in
            self?.updateIndex(rescanning: true)
        }
    }

    func reloadTree() {
        guard let root else { return }
        #if DEBUG
        mainThreadScans += 1
        #endif
        do {
            show(try VaultScanner.scan(root, showsUnsupportedFiles: config.showUnsupportedFiles))
            hasReadVault = true
            updateIndex()
        } catch {
            errorMessage = "Couldn't read the vault: \(error.localizedDescription)"
        }
    }

    /// Picks up changes made in Obsidian or by iCloud that FSEvents missed. Runs when the app becomes active.
    func refreshFromDisk() {
        reloadConfig()
        reportsScanError = true
        updateIndex(rescanning: true)
        // The index reports a change only once, and the note may have skipped that reload for edits since undone.
        openNote?.reloadIfUntouched()
        openBase?.sourceSession?.reloadIfUntouched()
    }

    /// Reads the vault's settings again, which Obsidian may have changed while this app was in the background.
    func reloadConfig() {
        guard let root else { return }
        let fresh = VaultConfig(vault: root)
        guard fresh != config else { return }
        let showsOtherFiles = fresh.showUnsupportedFiles != config.showUnsupportedFiles
        config = fresh
        if showsOtherFiles {
            updateIndex(rescanning: true)
        }
    }

    /// Call after the app writes a file in the vault, so the index and an open base catch up right away.
    func didWriteFile() {
        updateIndex()
    }

    private func show(_ scanned: [VaultItem]) {
        treeSerial += 1
        // Each assignment redraws the sidebar, and most scans find the same files.
        guard scanned != tree else { return }
        tree = scanned
        resolver = LinkResolver(tree: scanned)
        arrangeExplorer()
        keepShownExplorerSelection()
    }

    /// Sorts the tree for the sidebar. The scan already sorts it by name.
    private func arrangeExplorer() {
        explorerTree = sortOrder == .alphabetical ? tree : FileExplorer.sorted(tree, by: sortOrder, dates: fileDates)
    }

    /// Reads the files' dates from the index while the sidebar sorts by them, and sorts again when they changed.
    private func refreshFileDates() async {
        guard sortOrder.sortsByDate else {
            fileDates = [:]
            return
        }
        let dates = await index.fileDates
        guard dates != fileDates else { return }
        fileDates = dates
        arrangeExplorer()
    }

    /// Scans and indexes off the main thread, one pass at a time. Calls made during a pass add one more pass.
    private func updateIndex(rescanning: Bool = false) {
        needsIndexing = true
        needsRescan = needsRescan || rescanning
        guard indexing == nil else { return }
        indexing = Task {
            while needsIndexing {
                needsIndexing = false
                if needsRescan {
                    needsRescan = false
                    let reportsError = reportsScanError
                    reportsScanError = false
                    await rescanTree(reportingError: reportsError)
                }
                let changed = await index.update(files: tree.allFiles)
                guard !changed.isEmpty else { continue }
                indexGeneration += 1
                await refreshFileDates()
                if let note = openNote, changed.contains(note.item.path) {
                    note.reloadIfUntouched()
                }
                if let source = openBase?.sourceSession, changed.contains(source.item.path) {
                    source.reloadIfUntouched()
                }
            }
            indexing = nil
        }
    }

    private func rescanTree(reportingError: Bool) async {
        guard let root else { return }
        let serial = treeSerial
        let showsUnsupportedFiles = config.showUnsupportedFiles
        let scan = await Task.detached { Result { try VaultScanner.scan(root, showsUnsupportedFiles: showsUnsupportedFiles) } }.value
        // A scan on the main thread, or another vault, replaced the tree in the meantime.
        guard serial == treeSerial else { return }
        do {
            show(try scan.get())
        } catch {
            if reportingError {
                errorMessage = "Couldn't read the vault: \(error.localizedDescription)"
            }
        }
        if selection != nil, selectedItem == nil {
            selection = nil
        }
    }

    // MARK: Notes

    func toggleMode() {
        mode = mode == .editing ? .reading : .editing
    }

    func reveal(_ item: VaultItem) {
        expandFolders(above: item.path)
        selection = item.path
    }

    /// Opens the sidebar folders that hold `path`, in the filtered tree too.
    func expandFolders(above path: String) {
        var folder = ""
        for component in path.split(separator: "/").dropLast() {
            folder += folder.isEmpty ? String(component) : "/\(component)"
            expandedFolders.insert(folder)
            foldersClosedWhileFiltering.remove(folder)
        }
    }

    /// Opens `item` with `range` of its text selected and in view. In a canvas, the range is in the text of
    /// `card`, which the canvas selects and moves into view, as Obsidian does.
    func reveal(_ item: VaultItem, selecting range: NSRange, line: Int, inCard card: String? = nil) {
        if let card {
            pendingCanvasCard = CanvasCardFocus(path: item.path, card: card, line: line)
        } else {
            pendingSelection = NoteSelection(path: item.path, range: range, line: line)
        }
        reveal(item)
    }

    /// Opens the file a search found `line` in, at the line.
    func reveal(_ item: VaultItem, at line: SearchLine) {
        reveal(item, selecting: line.range, line: line.line, inCard: line.card)
    }

    /// File › New Note: creates `Untitled.md` where the vault's Files and links settings put new notes, opens it
    /// for editing and starts renaming it, as Obsidian does with a new note's title.
    func createNote() {
        createNote(inFolder: newNoteFolder)
    }

    // MARK: Moved and deleted files

    /// Points what the window shows and remembers at the paths `move` gave them: the open file, the selection,
    /// the open folders, the history and the recent files. Runs right after the move, before a scan could drop
    /// a selection it no longer finds.
    func follow(_ move: FileMove) {
        follow([move])
    }

    /// `follow` for several moves at once, as when picked rows move into a folder, with one scan of the vault for all
    /// of them.
    func follow(_ moves: [FileMove]) {
        guard !moves.isEmpty else { return }
        func moved(_ path: String) -> String? {
            moves.lazy.compactMap { $0.movedPath(path) }.first
        }
        // Before the new tree, which drops the picked rows it can't find. The open folders go first, so the rows
        // inside a moved open folder stay picked.
        expandedFolders = Set(expandedFolders.map { moved($0) ?? $0 })
        explorerSelection = Set(explorerSelection.map { moved($0) ?? $0 })
        reloadTree()
        for move in moves {
            history.follow(move)
            recentFiles.follow(move)
        }
        if let root {
            recentFiles.store(for: root)
        }
        if let anchor = pendingAnchor, let path = moved(anchor.path) {
            pendingAnchor = NoteAnchor(path: path, subpath: anchor.subpath, line: anchor.line, takesFocus: anchor.takesFocus, place: anchor.place)
        }
        if let selected = pendingSelection, let path = moved(selected.path) {
            pendingSelection = NoteSelection(path: path, range: selected.range, line: selected.line)
        }
        if let focus = pendingCanvasCard, let path = moved(focus.path) {
            pendingCanvasCard = CanvasCardFocus(path: path, card: focus.card, line: focus.line)
        }
        pendingFocus = pendingFocus.map { moved($0) ?? $0 }
        if let path = renamingPath.flatMap(moved) {
            renamingPath = path
        }

        guard let selected = selection, let path = moved(selected) else { return }
        if let note = openNote, let item = tree.item(atPath: path) {
            // The note stays open, with its edits and its place in the editor.
            note.relocate(to: item)
            followsMove = true
            selection = path
            followsMove = false
            saveWorkspace()
        } else {
            // A base or canvas reads its file by path, so it opens again from the new one. The history knows it.
            isMovingThroughHistory = true
            selection = path
            isMovingThroughHistory = false
        }
    }

    /// Stops showing the open file if it's `path` or inside it, as before a delete. The open note is saved
    /// first, and when it can't be, nothing changes and this returns false: closing it would keep its edits in a
    /// conflicted copy beside a file that's going away.
    func leaveFiles(inside path: String) -> Bool {
        guard let selected = selection, selected == path || selected.hasPrefix(path + "/") else { return true }
        if let note = openNote {
            note.saveIfNeeded()
            guard !note.isDirty else {
                errorMessage = "“\(note.item.name)” has edits that couldn't be saved. Use the banner above the note to keep or drop them first."
                return false
            }
        }
        if let base = openBase, !saveBaseSource() {
            errorMessage = "“\(base.item.name)” has edits that couldn't be saved. Use the banner above the source to keep or drop them first."
            return false
        }
        openBase?.commitEdit()
        openNote = nil
        selection = nil
        return true
    }

    /// Saves the open note, or keeps its unsaved edits in a conflicted copy and says so.
    func closeOpenNote() {
        guard let note = openNote, let copy = note.close() else { return }
        reloadTree()
        errorMessage = "Your edits to “\(note.item.name)” couldn't be saved to the file, so they were kept in “\(copy.deletingPathExtension().lastPathComponent)”."
    }

    /// Obsidian's Default view for new tabs and Default editing mode, for a note opening where no note showed.
    private func showAsNewTab() {
        if !modeIsChosen {
            mode = config.defaultViewMode == .preview ? .reading : .editing
        }
        showsMarkdownSource = !config.livePreview
    }

    private func openSelection() {
        closeOpenNote()
        closeBaseSource()
        showsBaseSource = false
        // A cell left mid-edit is saved, like a note is when you switch away from it.
        openBase?.commitEdit()
        openBase?.close()
        openBase = nil

        if let root, let item = selectedItem, item.kind != .folder {
            recentFiles.add(item.path)
            recentFiles.store(for: root)
            recordVisit(to: item)
            if autoRevealsActiveFile {
                revealInSidebar(item, showingSidebar: false)
            }
            if item.kind == .note, !lastFileWasNote {
                showAsNewTab()
            }
            lastFileWasNote = item.kind == .note
        } else if !isMovingThroughHistory {
            // A folder or nothing shows now, so Back returns to the file that showed.
            rememberPlace()
            history.leave()
        }
        // Cleared only now, so `rememberPlace` still sees the place a pending anchor is bringing back.
        if pendingAnchor?.path != selection {
            pendingAnchor = nil
        }
        modeIsChosen = false
        saveWorkspace()
        if let item = selectedItem, item.kind == .base {
            openNote = nil
            openBase = BaseDocument(item: item, vault: self)
            return
        }
        guard let item = selectedItem, item.kind == .note else {
            openNote = nil
            return
        }
        do {
            let note = try NoteSession(item: item)
            note.onSave = { [weak self] in self?.didWriteFile() }
            openNote = note
        } catch NoteStoreError.notUTF8 {
            openNote = nil
            errorMessage = "“\(item.name)” isn't UTF-8 text, so it can't be opened."
        } catch {
            openNote = nil
            errorMessage = "Couldn't open “\(item.name)”: \(error.localizedDescription)"
        }
    }
}
