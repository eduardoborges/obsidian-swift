import AppKit
import VaultKit

/// Edit › Cut, Copy and Paste on the board, as Obsidian's canvas does them. Each takes the pasteboard to use, so the
/// debug driver can work with one of its own and leave the user's clipboard alone.
extension CanvasViewer {
    /// Where Obsidian's `obsidian/canvas` sits on the Mac's pasteboard (see `ChromiumCustomData`).
    static let customDataType = NSPasteboard.PasteboardType(ChromiumCustomData.pasteboardType)

    /// Copy works on a read-only canvas too, as in Obsidian. None of the three acts while a card or label is edited in
    /// place, since its text field takes them.
    var canCopy: Bool { editing == nil && !selectedNodes.isEmpty }
    var canCut: Bool { isEditable && editing == nil && hasSelection }
    var canPaste: Bool { isEditable && editing == nil }

    /// Puts the selected cards, and the connections between them, on the pasteboard in Obsidian's format, so they
    /// paste into another canvas. A lone text card also leaves its Markdown as plain text, and a web page card its
    /// address, for pasting into a note.
    func copySelection(to pasteboard: NSPasteboard) {
        guard canCopy, let canvas = scene?.canvas, let clipboard = CanvasClipboard(copying: selectedNodes, from: canvas) else { return }
        let text = selectedNode.flatMap(copiedText(for:))
        pasteboard.declareTypes([Self.customDataType] + (text == nil ? [] : [.string]), owner: nil)
        pasteboard.setData(ChromiumCustomData.encode([(type: CanvasClipboard.type, data: clipboard.text)]), forType: Self.customDataType)
        if let text {
            pasteboard.setString(text, forType: .string)
        }
    }

    /// Copies the selected cards, then removes them with their connections, and the selected connections, as one step
    /// to undo.
    func cutSelection(to pasteboard: NSPasteboard) {
        guard canCut else { return }
        copySelection(to: pasteboard)
        edit("Cut") { canvas in
            canvas.remove(nodes: selectedNodes, edges: selectedEdges)
        }
    }

    /// Pastes in the middle of the view, as Obsidian does. It takes the first of these the pasteboard holds (see
    /// `CanvasClipboard.paste`): files, which become cards as a drop adds them; a picture, saved as
    /// `Pasted image ….png` where attachments go, even with text beside it; cards copied from a canvas, with new ids,
    /// which end up selected; a web address, as a web page card; or other text, as a text card ready to edit.
    func paste(from pasteboard: NSPasteboard) {
        guard canPaste else { return }
        let center = viewCenter
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let pictureType = pasteboard.availableType(from: AttachmentInserter.pictureTypes)
        let cards = pasteboard.data(forType: Self.customDataType).flatMap(ChromiumCustomData.decode)?[CanvasClipboard.type]
        let text = Self.pastedText(on: pasteboard)
        switch CanvasClipboard.paste(hasFileURLs: !urls.isEmpty, hasPicture: pictureType != nil, hasCards: cards != nil, hasText: text != nil) {
        case .files:
            addCards(for: urls, at: center, actionName: "Paste")
        case .picture:
            guard let pictureType, let data = pasteboard.data(forType: pictureType) else { return }
            pastePicture(data, at: center)
        case .cards:
            // As in Obsidian, cards that don't read paste nothing, not the text that came with them.
            guard let cards, let clipboard = CanvasClipboard(parsing: cards) else { return }
            var added: [String] = []
            edit("Paste") { canvas in
                added = canvas.paste(clipboard, centeredAt: center)
            }
            guard !added.isEmpty else { return }
            selectedNodes = Set(added)
            selectedEdges = []
        case .text:
            guard let text else { return }
            if let address = Self.webAddress(in: text) {
                addWebPage(address, at: center, actionName: "Paste")
            } else {
                addTextCard(at: center, text: text, actionName: "Paste")
            }
        case nil:
            break
        }
    }

    /// Plain text, or else the first web address, as Obsidian reads a paste.
    private static func pastedText(on pasteboard: NSPasteboard) -> String? {
        if let string = pasteboard.string(forType: .string), !string.isEmpty {
            return string
        }
        return (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.absoluteString
    }

    /// The `http` or `https` address that the whole text is, apart from spaces around it.
    private static func webAddress(in text: String) -> String? {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.contains(where: \.isWhitespace), let url = URL(string: address),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        return address
    }

    /// Saves the picture as `Pasted image ….png` in the attachment folder, off the main thread as a note's paste does,
    /// then adds its card. Pictures pasted in a row are saved one after another, so two never take the same name.
    private func pastePicture(_ data: Data, at point: CGPoint) {
        guard let vault, let root = vault.root else { return }
        let importer = AttachmentImporter(vault: root)
        let canvasPath = item.path
        let previous = pictureImport
        pictureImport = Task {
            await previous?.value
            let saved = await Task.detached {
                Result { try importer.writePastedImage(data, at: .now, forNoteAt: canvasPath) }
            }.value
            switch saved {
            case .success(let path):
                vault.reloadTree()
                // As in Obsidian, a canvas closed in the meantime gets no card.
                guard vault.openCanvas === self, let file = vault.tree.item(atPath: path) else { return }
                addFileCards([file], at: point, actionName: "Paste")
            case .failure(let error):
                vault.errorMessage = "Couldn't save the pasted picture: \(error.localizedDescription)"
            }
        }
    }
}
