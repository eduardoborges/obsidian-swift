import AppKit
import UniformTypeIdentifiers
import VaultKit

/// Pastes and drops files and pictures into the visual editor, as Obsidian does. A file from outside the vault is
/// copied into the attachment folder and embedded. A file in the vault, as the sidebar drags it, is linked where it
/// is, or embedded when it's an attachment. A picture on the pasteboard, as a screenshot leaves it, is saved as
/// `Pasted image ….png` and embedded. Text pastes as it always did, and inside a code block only text goes in.
/// A drag without file URLs can still hold files another app promised to write, as Photos and Mail drag them, or a
/// picture, as a browser drags one. Those are copied in or saved the same way.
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
        /// A picture's data in a drag, as a browser drags an image.
        case droppedPicture(Data)
        /// Files another app wrote into `folder` for a drop, plus what went wrong with the ones it didn't write. They're
        /// copied in like files from outside the vault, then the folder is removed.
        case promisedFiles([URL], folder: URL, failures: [String])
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
    static let pictureTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"), .init("public.heic")]
    /// Pictures in a drag. JPEG comes before TIFF, since a dropped JPEG is saved as it is.
    private static let droppedPictureTypes: [NSPasteboard.PasteboardType] = [.png, .init("public.jpeg"), .tiff, .init("public.heic")]
    private static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    /// The types of drags that hold promised files or a picture, which the text view registers for.
    static let promiseAndPictureTypes = promiseTypes + droppedPictureTypes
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

    /// What a drop adds from `pasteboard`, as `AttachmentImporter.drop` decides. `convertingHTML` is the vault's Convert
    /// pasted HTML to Markdown setting.
    static func drop(from pasteboard: NSPasteboard, convertingHTML: Bool) -> AttachmentImporter.Drop {
        let hasFileURLs = pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLsOnly)
        let promisedFileTypes = pasteboard.availableType(from: promiseTypes) == nil ? [] : promises(on: pasteboard).flatMap {
            $0.fileTypes.isEmpty ? [UTType.data.identifier] : $0.fileTypes
        }
        let hasPicture = pasteboard.availableType(from: droppedPictureTypes) != nil
        // Most drags hold only text, which is then read once, when it's dropped.
        guard hasFileURLs || !promisedFileTypes.isEmpty || hasPicture else { return .text }
        return AttachmentImporter.drop(
            hasFileURLs: hasFileURLs, promisedFileTypes: promisedFileTypes, hasPicture: hasPicture,
            text: pasteboard.string(forType: .string), markdown: pasteboard.string(forType: MarkdownTextView.markdownType),
            html: convertingHTML ? MarkdownTextView.html(on: pasteboard) : nil, url: MarkdownTextView.webAddress(on: pasteboard)
        )
    }

    /// What dropping a drag that `drop` says holds files or a picture would do: copy, when the point isn't in code. Nil
    /// when it can't add anything there, as for a drag of folders alone, which the drop would only refuse with an alert.
    func dragOperation(for info: NSDraggingInfo, adding drop: AttachmentImporter.Drop) -> NSDragOperation? {
        guard let textView, info.draggingSource as? NSTextView !== textView, drop != .text,
              drop != .files || Self.fileURLs(on: info.draggingPasteboard)?.contains(where: { !Self.isFolder($0) }) == true,
              let index = textView.dropIndex(at: textView.convert(info.draggingLocation, from: nil)), !isInsideCode(index) else { return nil }
        // A move is fine from the sidebar, but another app could delete its file once told it moved.
        let allowed = info.draggingSourceOperationMask
        let operations: [NSDragOperation] = info.draggingSource == nil ? [.copy, .generic, .link] : [.copy, .generic, .link, .move]
        return operations.first { allowed.contains($0) } ?? []
    }

    /// Adds what `drop` says the drag holds at the point it was dropped. Returns false when it adds nothing.
    func drop(_ info: NSDraggingInfo, adding drop: AttachmentImporter.Drop) -> Bool {
        guard let textView, let operation = dragOperation(for: info, adding: drop), !operation.isEmpty,
              let index = textView.dropIndex(at: textView.convert(info.draggingLocation, from: nil)) else { return false }
        let pasteboard = info.draggingPasteboard
        let target = NSRange(location: index, length: 0)
        switch drop {
        case .files:
            guard let urls = Self.fileURLs(on: pasteboard) else { return false }
            start(.files(urls), at: target, actionName: "Drop")
        case .promisedFiles:
            // The promises have to be called in before the drop returns, so the vault is checked first.
            let receivers = Self.promises(on: pasteboard)
            guard widgets?.context.vault?.root != nil, !receivers.isEmpty else { return false }
            start(at: target, actionName: "Drop", Self.receive(receivers))
        case .picture:
            guard let data = pasteboard.availableType(from: Self.droppedPictureTypes).flatMap(pasteboard.data(forType:)) else { return false }
            start(.droppedPicture(data), at: target, actionName: "Drop")
        case .text:
            return false
        }
        textView.window?.makeFirstResponder(textView)
        return true
    }

    private static func promises(on pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    #if DEBUG
    /// Adds `urls` as a drop of promised files does once the other app has written them into `folder`. AppKit calls in
    /// a promise only during a drag the pointer makes, so the debug driver starts here. `point` is in the text view's
    /// coordinates.
    func dropWrittenPromises(_ urls: [URL], in folder: URL, at point: NSPoint) {
        guard let textView, let index = textView.dropIndex(at: point) else { return }
        start(at: NSRange(location: index, length: 0), actionName: "Drop") { .promisedFiles(urls, folder: folder, failures: []) }
    }
    #endif

    /// Calls in the files `receivers` promise, into a new folder in the app's temporary folder. The returned closure
    /// waits until each of them is written or has failed, and gives them in the drag's order.
    nonisolated private static func receive(_ receivers: [NSFilePromiseReceiver]) -> @Sendable () async -> Payload {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Dropped files \(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (results, continuation) = AsyncStream.makeStream(of: (index: Int, file: Result<URL, any Error>).self)
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        var count = 0
        for (index, receiver) in receivers.enumerated() {
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                continuation.yield((index, error.map { .failure($0) } ?? .success(url)))
            }
            // A promise names its files once it's called in. Before that, older ones list a type per kind of file
            // rather than per file.
            count += receiver.fileNames.isEmpty ? max(receiver.fileTypes.count, 1) : receiver.fileNames.count
        }
        let expected = count
        return {
            var received: [(index: Int, file: Result<URL, any Error>)] = []
            for await result in results.prefix(expected) {
                received.append(result)
            }
            continuation.finish()
            var urls: [URL] = []
            var failures: [String] = []
            for (_, file) in received.sorted(by: { $0.index < $1.index }) {
                switch file {
                case .success(let url): urls.append(url)
                case .failure(let error): failures.append("A file dragged from another app didn’t arrive: \(error.localizedDescription)")
                }
            }
            return .promisedFiles(urls, folder: folder, failures: failures)
        }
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
        start(at: target, actionName: actionName) { payload }
    }

    /// Adds what `payload` gives at `target`, after the pastes and drops before it. The payload can take a while, as
    /// files another app promised do.
    private func start(at target: NSRange, actionName: String, _ payload: @escaping @Sendable () async -> Payload) {
        guard let context = widgets?.context, let vault = context.vault, let root = vault.root else {
            NSSound.beep()
            return
        }
        let notePath = context.notePath
        let id = UUID()
        targets[id] = target
        let previous = lastOperation
        lastOperation = Task {
            let payload = await payload()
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
            addPicture(to: &outcome) { try importer.writePastedImage(data, at: .now, forNoteAt: notePath) }
        case .droppedPicture(let data):
            addPicture(to: &outcome) { try importer.writeDroppedImage(data, at: .now, forNoteAt: notePath) }
        case .files(let urls):
            addFiles(urls, to: &outcome, importer: importer, forNoteAt: notePath)
        case .promisedFiles(let urls, let folder, let failures):
            outcome.failures += failures
            addFiles(urls, to: &outcome, importer: importer, forNoteAt: notePath)
            try? FileManager.default.removeItem(at: folder)
        }
        return outcome
    }

    nonisolated private static func addPicture(to outcome: inout Outcome, _ write: () throws -> String) {
        do {
            let path = try write()
            outcome.paths.append(path)
            outcome.copied.insert(path)
        } catch AttachmentImportError.unreadableImage {
            outcome.failures.append(AttachmentImportError.unreadableImage.localizedDescription)
        } catch {
            outcome.failures.append("The picture couldn’t be saved: \(error.localizedDescription)")
        }
    }

    nonisolated private static func addFiles(_ urls: [URL], to outcome: inout Outcome, importer: AttachmentImporter, forNoteAt notePath: String) {
        for item in importer.sort(urls, isFolder: isFolder) {
            switch item {
            case .vaultFile(let path):
                // A file the vault doesn't list can still get a link, so this makes sure it exists.
                if FileManager.default.fileExists(atPath: importer.root.appending(path: path).path(percentEncoded: false)) {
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
        let analysis = pasteAnalysis()
        let kind = pasteKind(on: pasteboard, analysis: analysis)
        if attachments?.paste(kind, from: pasteboard) != true {
            pasteText(kind, from: pasteboard, analysis: analysis)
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

    /// Files, promised files, pictures and the text types a drop reads. The text view picks a drag's type among the
    /// types it can read, and `.fileURL` isn't one of them, so the list also has the pasteboard's older name for file
    /// URLs. No other types, so the text view never drops anything itself at the raw drop point, which can fall inside
    /// hidden syntax (such as an embed's Markdown) and cut it in two.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .init("NSFilenamesPboardType")] + AttachmentInserter.promiseAndPictureTypes + Self.textDragTypes
    }

    /// A drag goes to `dragOperation(for:type:)` only with a type the text view can read, which leaves out promised
    /// files and pictures. This picks one of those for a drag that holds nothing else.
    override func preferredPasteboardType(
        from availableTypes: [NSPasteboard.PasteboardType], restrictedToTypesFrom allowedTypes: [NSPasteboard.PasteboardType]?
    ) -> NSPasteboard.PasteboardType? {
        if let type = super.preferredPasteboardType(from: availableTypes, restrictedToTypesFrom: allowedTypes) {
            return type
        }
        guard let allowedTypes else { return nil }
        return AttachmentInserter.promiseAndPictureTypes.first { availableTypes.contains($0) && allowedTypes.contains($0) }
    }

    /// A drag that holds files, or a picture without text of its own, belongs to the inserter, even where it adds
    /// nothing, as in code. Text goes in as `MarkdownTextView` drops it.
    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        let drop = AttachmentInserter.drop(from: dragInfo.draggingPasteboard, convertingHTML: convertsPastedHTML)
        guard drop != .text else { return super.dragOperation(for: dragInfo, type: type) }
        return attachments?.dragOperation(for: dragInfo, adding: drop) ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let drop = AttachmentInserter.drop(from: sender.draggingPasteboard, convertingHTML: convertsPastedHTML)
        guard drop != .text else { return super.performDragOperation(sender) }
        return attachments?.drop(sender, adding: drop) == true
    }
}
