import AppKit
import VaultKit

/// Pastes files and pictures into the visual editor, as Obsidian does. A file from outside the vault is copied into
/// the attachment folder and embedded, a file in the vault is linked where it is (embedded when it's an attachment),
/// and a picture on the pasteboard, as a screenshot leaves it, is saved as `Pasted image ….png` and embedded. Text
/// pastes as it always did, and inside a code block only text goes in.
///
/// Files are copied off the main thread, one paste or drop at a time, so two can't take the same free name. The
/// links go in once the files are written, as one step for Undo, where the paste or drop was made, a place that
/// moves along with any typing in the meantime.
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
        /// Whether a file was copied or written, so the tree has to catch up.
        var addedFiles = false
        /// Files in a format Obsidian doesn't accept, by name.
        var unsupported: [String] = []
        var folders: [String] = []
        /// What went wrong with each file that couldn't be copied or written.
        var failures: [String] = []
    }

    private weak var textView: LiveTextView?
    /// The note the editor shows, which the files are added for, and the vault it's in.
    private var context: () -> BlockContext? = { nil }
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

    func attach(_ textView: LiveTextView, context: @escaping () -> BlockContext?) {
        self.textView = textView
        self.context = context
    }

    // MARK: Paste

    /// Edit › Paste. Returns false to leave the paste to the text view: for text, and for anything inside code.
    func paste(from pasteboard: NSPasteboard) -> Bool {
        guard let textView, let payload = Self.payload(on: pasteboard) else { return false }
        let target = textView.selectedRange()
        guard !isInsideCode(target.location) else { return false }
        start(payload, at: target, actionName: "Paste")
        return true
    }

    /// Whether Paste adds what's on the pasteboard as a file, so the menu item is on even with no text to paste.
    func canPaste(from pasteboard: NSPasteboard) -> Bool {
        guard let textView, !isInsideCode(textView.selectedRange().location) else { return false }
        return Self.paste(from: pasteboard).map { $0 != .text } ?? false
    }

    private static func payload(on pasteboard: NSPasteboard) -> Payload? {
        switch paste(from: pasteboard) {
        case .files:
            return fileURLs(on: pasteboard).map(Payload.files)
        case .picture:
            return pasteboard.availableType(from: pictureTypes).flatMap(pasteboard.data(forType:)).map(Payload.picture)
        case .text, nil:
            return nil
        }
    }

    private static func paste(from pasteboard: NSPasteboard) -> AttachmentImporter.Paste? {
        AttachmentImporter.paste(
            hasFileURLs: pasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLsOnly),
            text: pasteboard.string(forType: .string),
            hasPicture: pasteboard.availableType(from: pictureTypes) != nil
        )
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL]? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLsOnly) as? [URL] ?? []
        return urls.isEmpty ? nil : urls
    }

    // MARK: Adding

    private var tracker: LivePreviewTracker? {
        (textView?.layoutManager as? LiveLayoutManager)?.tracker
    }

    private func isInsideCode(_ location: Int) -> Bool {
        tracker?.isInsideCode(location) ?? false
    }

    private func start(_ payload: Payload, at target: NSRange, actionName: String) {
        guard let context = context(), let vault = context.vault, let root = vault.root else {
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
                outcome.paths.append(try importer.writePastedImage(data, at: .now, forNoteAt: notePath))
                outcome.addedFiles = true
            } catch AttachmentImportError.unreadableImage {
                outcome.failures.append(AttachmentImportError.unreadableImage.localizedDescription)
            } catch {
                outcome.failures.append("The pasted picture couldn’t be saved: \(error.localizedDescription)")
            }
        case .files(let urls):
            let items = importer.sort(urls) { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            for item in items {
                switch item {
                case .vaultFile(let path):
                    outcome.paths.append(path)
                case .outsideFile(let url):
                    do {
                        outcome.paths.append(try importer.copy(url, forNoteAt: notePath))
                        outcome.addedFiles = true
                    } catch {
                        outcome.failures.append("“\(url.lastPathComponent)” couldn’t be copied into the vault: \(error.localizedDescription)")
                    }
                case .folder(let name):
                    outcome.folders.append(name)
                case .unsupported(let name):
                    outcome.unsupported.append(name)
                }
            }
        }
        return outcome
    }

    private func finish(_ outcome: Outcome, id: UUID, vault: VaultModel, notePath: String, actionName: String) {
        let target = targets.removeValue(forKey: id)
        // The links are written once the tree has the new files, so a name no other file has gets no folder.
        if outcome.addedFiles {
            vault.reloadTree()
        }
        let files = outcome.paths.compactMap { vault.tree.item(atPath: vault.tree.spelledOnDisk($0)) }
        let formatter = LinkFormatter(resolver: vault.resolver, settings: outcome.settings)
        let text = AttachmentImporter.markdown(for: files, from: notePath, formatter: formatter)
        let inserted = target.map { insert(text, at: $0, actionName: actionName) } ?? false
        #if DEBUG
        lastReport = "inserted=\((inserted ? text : "nothing").debugDescription) files=\(outcome.paths) unsupported=\(outcome.unsupported) folders=\(outcome.folders) failures=\(outcome.failures)"
        #endif
        report(outcome, vault: vault)
    }

    /// One `replaceCharacters`, so Undo takes the links out in one step. The caret goes after them unless it moved
    /// elsewhere while the files were copied.
    private func insert(_ text: String, at target: NSRange, actionName: String) -> Bool {
        guard !text.isEmpty, let textView, let storage = textView.textStorage, NSMaxRange(target) <= storage.length else { return false }
        if textView.hasMarkedText() {
            textView.unmarkText()
        }
        let movesCaret = actionName == "Drop" || textView.selectedRange() == target
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: target, replacementString: text) else { return false }
        storage.replaceCharacters(in: target, with: text)
        textView.didChangeText()
        textView.undoManager?.setActionName(actionName)
        textView.breakUndoCoalescing()
        if movesCaret {
            let caret = NSRange(location: target.location + (text as NSString).length, length: 0)
            textView.setSelectedRange(caret)
            textView.scrollRangeToVisible(caret)
        }
        return true
    }

    /// An alert for what wasn't added: files Obsidian doesn't take, folders, and copies that failed.
    private func report(_ outcome: Outcome, vault: VaultModel) {
        let quoted = { (names: [String]) in names.map { "“\($0)”" }.formatted(.list(type: .and)) }
        var reasons: [String] = []
        if !outcome.unsupported.isEmpty {
            let verb = outcome.unsupported.count == 1 ? "isn’t" : "aren’t"
            reasons.append("\(quoted(outcome.unsupported)) \(verb) in a format Obsidian accepts. It accepts notes, bases, canvases, images, audio, video and PDFs.")
        }
        if !outcome.folders.isEmpty {
            let verb = outcome.folders.count == 1 ? "is a folder" : "are folders"
            reasons.append("\(quoted(outcome.folders)) \(verb). Add the files inside instead.")
        }
        reasons += outcome.failures
        guard !reasons.isEmpty else { return }
        let count = outcome.unsupported.count + outcome.folders.count + outcome.failures.count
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
}

extension LiveTextView {
    private var attachments: AttachmentInserter? {
        (delegate as? VisualEditor.Coordinator)?.attachments
    }

    override func paste(_ sender: Any?) {
        if attachments?.paste(from: .general) != true {
            super.paste(sender)
        }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(paste(_:)), isEditable, attachments?.canPaste(from: .general) == true {
            return true
        }
        return super.validateMenuItem(menuItem)
    }
}
