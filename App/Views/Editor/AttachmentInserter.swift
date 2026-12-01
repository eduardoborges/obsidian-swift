import AppKit
import VaultKit

/// Pastes and drops files and pictures into the visual editor, as Obsidian does. A file from outside the vault is
/// copied into the attachment folder and embedded. A file in the vault, as the sidebar drags it, is linked where it
/// is, or embedded when it's an attachment. A picture on the pasteboard, as a screenshot leaves it, is saved as
/// `Pasted image ….png` and embedded. Text pastes as it always did, and inside a code block only text goes in.
///
/// Files are copied off the main thread, one paste or drop at a time, so two can't take the same free name. The
/// links go in once the files are written, as one Undo step, at the place the paste or drop was made. That place
/// moves with any typing in the meantime.
@MainActor
final class AttachmentInserter {
    nonisolated enum Payload: Sendable {
        /// File URLs, as the Finder and the sidebar put them on the pasteboard.
        case files([URL])
        /// A picture's data, as a screenshot or an app's Copy puts it on the pasteboard.
        case picture(Data)
    }

    /// What a paste or drop added and what it couldn't.
    nonisolated struct Outcome: Sendable {
        /// How links to the files are written.
        let settings: AppSettings
        /// The vault paths to link, in the order they came.
        var paths: [String] = []
        /// The ones among `paths` that were copied or written into the vault, which are embedded whatever they are.
        var copied: Set<String> = []
        var folders: [String] = []
        /// What went wrong with each file that couldn't be copied or written, or that's gone from the vault.
        var failures: [String] = []
    }

    private weak var textView: LiveTextView?
    /// The editor's embeds and tables. Its context is the note the files are added for and the vault it's in.
    private weak var widgets: EditorWidgetHost?
    /// Where each paste or drop still copying goes, moved along with the edits since.
    private var targets: [UUID: NSRange] = [:]
    /// The last paste or drop, which the next one waits for.
    private(set) var lastOperation: Task<Void, Never>?
    #if DEBUG
    /// What the last paste or drop did, for the debug driver.
    private(set) var lastReport = ""
    #endif

    /// Pictures on the pasteboard, PNG first since it's saved as it is.
    private static let pictureTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"), .init("public.heic")]
    private static let fileURLsOnly: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    func attach(_ textView: LiveTextView, widgets: EditorWidgetHost) {
        self.textView = textView
        self.widgets = widgets
    }

    // MARK: Paste

    /// Edit › Paste of what `kind` says `pasteboard` holds. Returns false to leave the paste to the text view: for
    /// text, and for anything inside code.
    func paste(_ kind: AttachmentImporter.Paste?, from pasteboard: NSPasteboard) -> Bool {
        guard let textView, let payload = Self.payload(kind, on: pasteboard) else { return false }
        let target = textView.selectedRange()
        guard !isInsideCode(target.location) else { return false }
        start(payload, at: target, actionName: "Paste")
        return true
    }

    /// Whether Paste adds what's on the pasteboard as a file, so the menu item is on even with no text to paste.
    func canPaste(from pasteboard: NSPasteboard) -> Bool {
        guard let textView, !isInsideCode(textView.selectedRange().location) else { return false }
        // Whether Paste is on doesn't depend on converting HTML, so the conversion is skipped here, where every menu
        // validation would run it.
        switch Self.paste(from: pasteboard, convertingHTML: false) {
        case .files, .picture: return true
        case .markdown, .text, nil: return false
        }
    }

    private static func payload(_ kind: AttachmentImporter.Paste?, on pasteboard: NSPasteboard) -> Payload? {
        switch kind {
        case .files:
            return fileURLs(on: pasteboard).map(Payload.files)
        case .picture:
            return pasteboard.availableType(from: pictureTypes).flatMap(pasteboard.data(forType:)).map(Payload.picture)
        case .markdown, .text, nil:
            return nil
        }
    }

    /// What Paste adds from `pasteboard`. `convertingHTML` is the vault's Convert pasted HTML to Markdown setting.
    static func paste(from pasteboard: NSPasteboard, convertingHTML: Bool) -> AttachmentImporter.Paste? {
        AttachmentImporter.paste(
            hasFileURLs: pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLsOnly),
            text: pasteboard.string(forType: .string),
            hasPicture: pasteboard.availableType(from: pictureTypes) != nil,
            html: convertingHTML ? pasteboard.string(forType: .html) : nil
        )
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL]? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLsOnly) as? [URL] ?? []
        return urls.isEmpty ? nil : urls
    }

    nonisolated private static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    // MARK: Drop

    /// What a drag over the text would do: copy when it holds files and the point isn't in code. Nil when it can't
    /// add anything there, as for a drag of folders alone, which the drop would only refuse with an alert.
    func dragOperation(for info: NSDraggingInfo) -> NSDragOperation? {
        guard let textView, info.draggingSource as? NSTextView !== textView,
              Self.fileURLs(on: info.draggingPasteboard)?.contains(where: { !Self.isFolder($0) }) == true,
              let index = dropIndex(at: textView.convert(info.draggingLocation, from: nil)), !isInsideCode(index) else { return nil }
        // A move is fine from the sidebar, but another app could delete its file once told it moved.
        let allowed = info.draggingSourceOperationMask
        let operations: [NSDragOperation] = info.draggingSource == nil ? [.copy, .generic, .link] : [.copy, .generic, .link, .move]
        return operations.first { allowed.contains($0) } ?? []
    }

    /// Adds the files of a drag at the point it was dropped. Returns false when it adds nothing.
    func drop(_ info: NSDraggingInfo) -> Bool {
        guard let textView, let operation = dragOperation(for: info), !operation.isEmpty,
              let urls = Self.fileURLs(on: info.draggingPasteboard) else { return false }
        return drop(urls, at: textView.convert(info.draggingLocation, from: nil))
    }

    /// `point` is in the text view's coordinates.
    func drop(_ urls: [URL], at point: NSPoint) -> Bool {
        guard let textView, let index = dropIndex(at: point), !isInsideCode(index) else { return false }
        textView.window?.makeFirstResponder(textView)
        start(.files(urls), at: NSRange(location: index, length: 0), actionName: "Drop")
        return true
    }

    /// Where text dropped at `point` goes. It skips past hidden syntax, which a drop would cut in two, such as an
    /// embed's Markdown or the folded frontmatter (which takes no typing either), and past a list item's marker.
    private func dropIndex(at point: NSPoint) -> Int? {
        guard let textView, let storage = textView.textStorage else { return nil }
        var index = textView.characterIndexForInsertion(at: point)
        guard index != NSNotFound else { return nil }
        index = min(index, storage.length)
        var run = NSRange()
        while index > 0, index < storage.length,
              storage.attribute(.liveHidden, at: index - 1, effectiveRange: nil) != nil,
              storage.attribute(.liveHidden, at: index, effectiveRange: &run) != nil {
            index = NSMaxRange(run)
        }
        return tracker?.snappedCaret(index, movingBackward: false) ?? index
    }

    // MARK: Adding

    private var tracker: LivePreviewTracker? {
        (textView?.layoutManager as? LiveLayoutManager)?.tracker
    }

    private func isInsideCode(_ location: Int) -> Bool {
        guard let tracker, let text = textView?.string as NSString? else { return false }
        return AttachmentImporter.isInCode(location, in: text, tracker: tracker)
    }

    private func start(_ payload: Payload, at target: NSRange, actionName: String) {
        guard let context = widgets?.context, let vault = context.vault, let root = vault.root else {
            NSSound.beep()
            return
        }
        let notePath = context.notePath
        let id = UUID()
        targets[id] = target
        let previous = lastOperation
        lastOperation = Task {
            await previous?.value
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.add(payload, to: root, forNoteAt: notePath)
            }.value
            finish(outcome, id: id, vault: vault, notePath: notePath, actionName: actionName)
        }
    }

    /// Copies or writes the files. Blocks, so it runs off the main thread.
    nonisolated private static func add(_ payload: Payload, to root: URL, forNoteAt notePath: String) -> Outcome {
        let importer = AttachmentImporter(vault: root)
        var outcome = Outcome(settings: importer.settings)
        switch payload {
        case .picture(let data):
            do {
                let path = try importer.writePastedImage(data, at: .now, forNoteAt: notePath)
                outcome.paths.append(path)
                outcome.copied.insert(path)
            } catch AttachmentImportError.unreadableImage {
                outcome.failures.append(AttachmentImportError.unreadableImage.localizedDescription)
            } catch {
                outcome.failures.append("The pasted picture couldn’t be saved: \(error.localizedDescription)")
            }
        case .files(let urls):
            let items = importer.sort(urls, isFolder: isFolder)
            for item in items {
                switch item {
                case .vaultFile(let path):
                    // A file the vault doesn't list can still get a link, so this makes sure it exists.
                    if FileManager.default.fileExists(atPath: root.appending(path: path).path(percentEncoded: false)) {
                        outcome.paths.append(path)
                    } else {
                        outcome.failures.append("“\(path)” isn’t in the vault anymore.")
                    }
                case .outsideFile(let url):
                    do {
                        let path = try importer.copy(url, forNoteAt: notePath)
                        outcome.paths.append(path)
                        outcome.copied.insert(path)
                    } catch {
                        outcome.failures.append("“\(url.lastPathComponent)” couldn’t be copied into the vault: \(error.localizedDescription)")
                    }
                case .folder(let name):
                    outcome.folders.append(name)
                }
            }
        }
        return outcome
    }

    private func finish(_ outcome: Outcome, id: UUID, vault: VaultModel, notePath: String, actionName: String) {
        let target = targets.removeValue(forKey: id)
        // The links are written once the tree has the new files, so a name no other file has gets no folder. A file
        // that was in the vault already may be newer than the tree too.
        let isListed = { (path: String) in vault.tree.item(atPath: vault.tree.spelledOnDisk(path)) != nil }
        if !outcome.copied.isEmpty || !outcome.paths.allSatisfy(isListed) {
            vault.reloadTree()
        }
        let found = outcome.paths.compactMap { path -> (path: String, file: VaultItem)? in
            let spelled = vault.tree.spelledOnDisk(path)
            if let file = vault.tree.item(atPath: spelled) {
                return (path, file)
            }
            // A file the vault leaves out for its format still gets a link, whether it was copied in or was there
            // already. Any other file it leaves out is hidden, like one whose name starts with a period, and gets none.
            guard let root = vault.root,
                  let file = AttachmentImporter.unlistedFile(atPath: spelled, in: root, showsUnsupportedFiles: vault.config.showUnsupportedFiles)
            else { return nil }
            return (path, file)
        }
        let unlisted = outcome.paths.filter { path in !found.contains { $0.path == path } }
        let formatter = LinkFormatter(resolver: vault.resolver, settings: outcome.settings)
        let copied = Set(found.filter { outcome.copied.contains($0.path) }.map(\.file.path))
        let text = AttachmentImporter.markdown(for: found.map(\.file), copied: copied, from: notePath, formatter: formatter)
        let inserted = target.map { insert(text, at: $0, actionName: actionName) } ?? false
        #if DEBUG
        lastReport = "inserted=\((inserted ? text : "nothing").debugDescription) files=\(outcome.paths) unlisted=\(unlisted) folders=\(outcome.folders) failures=\(outcome.failures)"
        #endif
        let unlinked = inserted ? [] : copied.map { ($0 as NSString).lastPathComponent }.sorted()
        report(outcome, unlinked: unlinked, unlisted: unlisted, vault: vault)
    }

    /// One `replaceCharacters`, so Undo takes the links out in one step. The caret goes after them unless it moved
    /// elsewhere while the files were copied.
    private func insert(_ links: String, at target: NSRange, actionName: String) -> Bool {
        guard !links.isEmpty, let textView, let storage = textView.textStorage, NSMaxRange(target) <= storage.length else { return false }
        if textView.hasMarkedText() {
            textView.unmarkText()
        }
        let movesCaret = actionName == "Drop" || textView.selectedRange() == target
        // Under a table the links bring their own line breaks. Otherwise the editor's typing rule would refuse
        // this change and make the edit later, on its own.
        let edit = AttachmentImporter.insertion(of: links, at: target, in: storage.string as NSString, tables: widgets?.drawnTables ?? [])
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.didChangeText()
        textView.undoManager?.setActionName(actionName)
        textView.breakUndoCoalescing()
        if movesCaret, let caret = edit.caret.map({ NSRange(location: $0, length: 0) }) {
            textView.setSelectedRange(caret)
            textView.scrollRangeToVisible(caret)
        }
        return true
    }

    /// An alert for what wasn't added: folders, copies that failed, files copied in whose links couldn't go in the
    /// note (`unlinked`), as when it was reloaded from disk in the meantime, and hidden files, copied in or not
    /// (`unlisted`, by vault path).
    private func report(_ outcome: Outcome, unlinked: [String], unlisted: [String], vault: VaultModel) {
        let quoted = { (names: [String]) in names.map { "“\($0)”" }.formatted(.list(type: .and)) }
        var reasons: [String] = []
        if !outcome.folders.isEmpty {
            let verb = outcome.folders.count == 1 ? "is a folder" : "are folders"
            reasons.append("\(quoted(outcome.folders)) \(verb). Add the files inside instead.")
        }
        reasons += outcome.failures
        if !unlinked.isEmpty {
            let files = unlinked.count == 1 ? "is in the vault, but its link" : "are in the vault, but their links"
            reasons.append("\(quoted(unlinked)) \(files) couldn’t go in the note, which changed in the meantime.")
        }
        if !unlisted.isEmpty {
            let copies = unlisted.filter(outcome.copied.contains)
            let others = unlisted.filter { !outcome.copied.contains($0) }
            var sentences: [String] = []
            if !copies.isEmpty {
                let files = copies.count == 1 ? "was copied into the vault, but it’s hidden there, so it" : "were copied into the vault, but they’re hidden there, so they"
                sentences.append("\(quoted(copies)) \(files) got no link.")
            }
            if !others.isEmpty {
                let files = others.count == 1 ? "is hidden in the vault, so it" : "are hidden in the vault, so they"
                sentences.append("\(quoted(others)) \(files) got no link.")
            }
            sentences.append("Files and folders whose names start with a period are hidden.")
            reasons.append(sentences.joined(separator: " "))
        }
        guard !reasons.isEmpty else { return }
        let count = outcome.folders.count + outcome.failures.count + unlinked.count + unlisted.count
        let title = count == 1 ? "An item wasn’t added to the note" : "\(count) items weren’t added to the note"
        guard let window = textView?.window else {
            vault.errorMessage = reasons.joined(separator: "\n\n")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = reasons.joined(separator: "\n\n")
        alert.beginSheetModal(for: window)
    }

    // MARK: Edits in the meantime

    /// Moves the places that pastes and drops still copying go to, as the text changes under them.
    func textDidChange(_ edit: LivePreviewTracker.Edit) {
        guard !targets.isEmpty else { return }
        targets = targets.compactMapValues { AttachmentImporter.target($0, after: edit) }
    }

    /// The note was loaded again, as after a change on disk. Pastes and drops still copying lose their place, so
    /// their files are left unlinked and listed in an alert, even when the place was the start or the end.
    func textWasReplaced() {
        targets.removeAll()
    }
}

extension LiveTextView {
    private var attachments: AttachmentInserter? {
        (delegate as? VisualEditor.Coordinator)?.attachments
    }

    override func paste(from pasteboard: NSPasteboard) {
        let kind = pasteKind(on: pasteboard)
        if attachments?.paste(kind, from: pasteboard) != true {
            pasteText(kind, from: pasteboard)
        }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(paste(_:)), isEditable, attachments?.canPaste(from: .general) == true {
            return true
        }
        return super.validateMenuItem(menuItem)
    }

    /// The text view doesn't register for drags by itself once it's in a window, so without this nothing dragged
    /// from the Finder or the sidebar reaches it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDragTypeRegistration()
    }

    /// Files only. The text view would drop text at the raw drop point, which can fall inside hidden syntax, such as
    /// an embed's Markdown, and cut it in two. The text view picks a drag's type among the types it can read, and
    /// `.fileURL` isn't one of them, so the list also has the pasteboard's older name for file URLs.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .init("NSFilenamesPboardType")]
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        attachments?.dragOperation(for: dragInfo) ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        attachments?.drop(sender) == true
    }
}
