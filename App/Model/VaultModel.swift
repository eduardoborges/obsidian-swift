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
}

/// Text to select in a note once it shows, like a mention picked in the backlinks inspector.
struct NoteSelection: Equatable {
    let path: String
    /// In UTF-16 units, the way `NSTextView` counts.
    let range: NSRange
    /// Zero-based. Reading view scrolls to the block that holds it.
    let line: Int
}

@Observable
final class VaultModel {
    private(set) var root: URL?
    private(set) var tree: [VaultItem] = []
    private(set) var resolver = LinkResolver(tree: [])
    private(set) var openNote: NoteSession?
    private(set) var openBase: BaseDocument?
    /// Every file's base record, links, tags, headings and text, kept current as files change.
    @ObservationIgnored private(set) var index = VaultIndex()
    /// Goes up each time the index sees a file change, so an open base can show the new values.
    private(set) var indexGeneration = 0
    /// The files opened last in this vault, kept for it between launches.
    private(set) var recentFiles = RecentFiles()
    /// Where Go › Back and Forward lead. The app has one window, so this is the window's history.
    var history = NavigationHistory()

    var mode: NoteMode = .editing {
        didSet { saveWorkspace() }
    }
    /// Edit the raw Markdown instead of the visual editor.
    var showsMarkdownSource = false
    /// The backlinks inspector, open or closed as it was at the last launch.
    var showsBacklinks = UserDefaults.standard.bool(forKey: "showsBacklinks") {
        didSet { UserDefaults.standard.set(showsBacklinks, forKey: "showsBacklinks") }
    }
    var expandedFolders: Set<String> = [] {
        didSet { saveWorkspace() }
    }
    var isChoosingVault = false
    var isShowingQuickOpen = false
    var errorMessage: String?
    /// Set when following `[[Note#Heading]]`, or a link to the note already open, and cleared once the editor or
    /// reading view scrolls there.
    var pendingAnchor: NoteAnchor?
    /// Cleared once the editor or reading view shows it.
    var pendingSelection: NoteSelection?
    /// The path of a file whose view takes the keyboard once it appears, as after the quick switcher opens it:
    /// a note's editor, a note in reading view, a base's table or an attachment.
    var pendingFocus: String?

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
    /// Whether changes to what the window shows are stored for the next launch. Off until the stored ones are
    /// back, so opening a vault doesn't overwrite them with an empty window.
    @ObservationIgnored var keepsWorkspace = false
    /// Whether the open vault's folder could be read when it opened. An empty vault counts.
    @ObservationIgnored private(set) var hasReadVault = false

    var selection: String? {
        didSet {
            guard selection != oldValue else { return }
            openSelection()
        }
    }

    var selectedItem: VaultItem? {
        selection.flatMap { tree.item(atPath: $0) }
    }

    func start() {
        #if DEBUG
        if Snapshot.configure(self) { return }
        #endif
        if let url = VaultBookmark.restore() {
            open(url)
            restoreWorkspace()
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
        restoreWorkspace()
    }

    func open(_ url: URL) {
        keepsWorkspace = false
        closeOpenNote()
        openNote = nil
        // The stream needs the folder's access, so it stops first.
        watcher?.stop()
        root?.stopAccessingSecurityScopedResource()

        root = url
        recentFiles = RecentFiles(storedFor: url)
        index = VaultIndex()
        selection = nil
        expandedFolders = []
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
        do {
            show(try VaultScanner.scan(root))
            hasReadVault = true
            updateIndex()
        } catch {
            errorMessage = "Couldn't read the vault: \(error.localizedDescription)"
        }
    }

    /// Picks up changes made in Obsidian or by iCloud that FSEvents missed. Runs when the app becomes active.
    func refreshFromDisk() {
        reportsScanError = true
        updateIndex(rescanning: true)
        // The index reports a change only once, and the note may have skipped that reload for edits since undone.
        openNote?.reloadIfUntouched()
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
                if let note = openNote, changed.contains(note.item.path) {
                    note.reloadIfUntouched()
                }
            }
            indexing = nil
        }
    }

    private func rescanTree(reportingError: Bool) async {
        guard let root else { return }
        let serial = treeSerial
        let scan = await Task.detached { Result { try VaultScanner.scan(root) } }.value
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
        var folder = ""
        for component in item.path.split(separator: "/").dropLast() {
            folder += folder.isEmpty ? String(component) : "/\(component)"
            expandedFolders.insert(folder)
        }
        selection = item.path
    }

    /// Opens `item` with `range` of its text selected and in view.
    func reveal(_ item: VaultItem, selecting range: NSRange, line: Int) {
        pendingSelection = NoteSelection(path: item.path, range: range, line: line)
        reveal(item)
    }

    /// Creates `Untitled.md` in the selected folder, or next to the selected file.
    func createNote() {
        guard let root else { return }

        let folderPath: String = if let item = selectedItem {
            item.kind == .folder ? item.path : item.path.split(separator: "/").dropLast().joined(separator: "/")
        } else {
            ""
        }
        let folder = folderPath.isEmpty ? root : root.appending(path: folderPath)

        let url: URL
        do {
            url = try NoteStore.createUntitledNote(in: folder)
        } catch {
            errorMessage = "Couldn't create the note: \(error.localizedDescription)"
            return
        }

        reloadTree()
        mode = .editing
        let path = folderPath.isEmpty ? url.lastPathComponent : "\(folderPath)/\(url.lastPathComponent)"
        if let item = tree.item(atPath: path) {
            reveal(item)
        }
    }

    /// Saves the open note, or keeps its unsaved edits in a conflicted copy and says so.
    func closeOpenNote() {
        guard let note = openNote, let copy = note.close() else { return }
        reloadTree()
        errorMessage = "Your edits to “\(note.item.name)” couldn't be saved to the file, so they were kept in “\(copy.deletingPathExtension().lastPathComponent)”."
    }

    private func openSelection() {
        closeOpenNote()
        // A cell left mid-edit is saved, like a note is when you switch away from it.
        openBase?.commitEdit()
        openBase?.close()
        openBase = nil

        if pendingAnchor?.path != selection {
            pendingAnchor = nil
        }
        if let root, let item = selectedItem, item.kind != .folder {
            recentFiles.add(item.path)
            recentFiles.store(for: root)
            recordVisit(to: item)
        } else if !isMovingThroughHistory {
            // A folder or nothing shows now, so Back returns to the file that showed.
            history.leave()
        }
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
