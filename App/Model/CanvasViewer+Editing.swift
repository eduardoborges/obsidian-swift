import AppKit
import SwiftUI
import VaultKit

/// Editing the canvas, as Obsidian does: each change goes into the document, which saves it after a short pause,
/// and onto the window's undo stack as one step.
extension CanvasViewer {
    /// Off for Read-Only, a canvas the app can't save without dropping entries, and one in conflict.
    var isEditable: Bool {
        !isReadOnly && document.canBeSaved && !document.hasConflict && document.loadError == nil
    }

    /// Why the canvas can't be changed now, for the controls' tooltip. `nil` when it can.
    var readOnlyReason: String? {
        if document.canvas != nil, !document.canBeSaved {
            return "This canvas has entries the app can't read, so it's read-only. Saving it would drop them."
        }
        if document.hasConflict { return "This canvas changed on disk. Pick a version to keep editing." }
        if isReadOnly { return "Read-only. Turn it off in the Canvas menu to edit." }
        return nil
    }

    // MARK: Changes and undo

    /// Makes `change` to the canvas as one step that Undo takes back under `actionName`. Beeps when the canvas
    /// can't be edited.
    func edit(_ actionName: String, _ change: (inout CanvasFile) -> Void) {
        // An edit in place still open goes on the stack first. Its step restores the canvas from before it began,
        // so a change made in between would otherwise undo along with it.
        endEditing()
        guard isEditable, var canvas = document.canvas else {
            NSSound.beep()
            return
        }
        let before = canvas
        change(&canvas)
        guard canvas != before else { return }
        document.update(canvas)
        refreshScene()
        registerUndo(actionName, restoring: before)
    }

    /// Lets Undo put `before` back. Undoing registers the way back, which is what Redo runs.
    func registerUndo(_ actionName: String, restoring before: CanvasFile) {
        undoManager?.registerUndo(withTarget: self) { viewer in
            guard let current = viewer.document.canvas else { return }
            // An edit in place that's still open has nothing to undo yet, and ending it here would register a step.
            viewer.editing = nil
            viewer.canvasBeforeEditing = nil
            viewer.document.update(before)
            viewer.refreshScene()
            viewer.registerUndo(actionName, restoring: current)
        }
        undoManager?.setActionName(actionName)
    }

    /// The document read a new version from disk: the canvas shows it, and the steps made over the old one go.
    func didReplaceCanvas() {
        editing = nil
        canvasBeforeEditing = nil
        gesture = nil
        marquee = nil
        guides = []
        pendingConnection = nil
        refreshScene()
        // Removing only this canvas's actions leaves their empty groups on the stack, and Undo still offers them.
        undoManager?.removeAllActions()
    }

    /// Picks the version on disk after a conflict.
    func useVersionOnDisk() {
        guard document.useVersionOnDisk() else {
            NSSound.beep()
            return
        }
        didReplaceCanvas()
    }

    /// The window moves on to another file, or the app quits: edits save now, and Undo forgets this canvas's
    /// steps, since the window no longer shows it. Says where the edits went when they couldn't go into the file.
    @discardableResult
    func close() -> CanvasCloseOutcome? {
        endEditing()
        let undoManager = undoManager
        self.undoManager = nil
        undoManager?.removeAllActions(withTarget: self)
        return document.close()
    }

    // MARK: Adding cards

    /// The middle of the view, in canvas units, where the toolbar adds cards.
    var viewCenter: CGPoint {
        canvasPoint(CGPoint(x: size.width / 2, y: size.height / 2))
    }

    /// A frame of `size` centered on `point`, on the grid when snapping to it.
    func placedFrame(size: CGSize, centeredAt point: CGPoint) -> CGRect {
        var origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        if snapsToGrid {
            let grid = CanvasSnapping.gridSize
            origin = CGPoint(x: (origin.x / grid).rounded() * grid, y: (origin.y / grid).rounded() * grid)
        }
        return CGRect(origin: origin, size: size)
    }

    /// A new text card around `point`, or the middle of the view, holding `text` and ready to type in.
    func addTextCard(at point: CGPoint? = nil, text: String = "", actionName: String? = nil) {
        var added: CanvasNode?
        edit(actionName ?? "Add Card") { canvas in
            added = canvas.addNode(.text(text), frame: placedFrame(size: CanvasNode.textCardSize, centeredAt: point ?? viewCenter))
        }
        guard let added else { return }
        selection = added.id
        beginEditing(.card(added.id))
    }

    /// Cards for vault files, side by side from `point`. Notes, bases and canvases get Obsidian's size, and an
    /// image keeps its proportions.
    func addFileCards(_ files: [VaultItem], at point: CGPoint, actionName: String? = nil) {
        guard !files.isEmpty else { return }
        var added: [String] = []
        edit(actionName ?? (files.count == 1 ? "Add Card" : "Add Cards")) { canvas in
            let sizes = files.map(cardSize(for:))
            let totalWidth = sizes.map(\.width).reduce(0, +) + CGFloat(files.count - 1) * CanvasSnapping.gridSize
            var x = point.x - totalWidth / 2
            for (file, size) in zip(files, sizes) {
                let frame = placedFrame(size: size, centeredAt: CGPoint(x: x + size.width / 2, y: point.y))
                added.append(canvas.addNode(.file(file.path, subpath: nil), frame: frame).id)
                x += size.width + CanvasSnapping.gridSize
            }
        }
        selectedNodes = Set(added)
        selectedEdges = []
        requestFocus()
    }

    func addWebPage(_ address: String, at point: CGPoint, actionName: String? = nil) {
        var added: CanvasNode?
        edit(actionName ?? "Add Card") { canvas in
            added = canvas.addNode(.link(address), frame: placedFrame(size: CanvasNode.fileCardSize, centeredAt: point))
        }
        if let added { selection = added.id }
        requestFocus()
    }

    /// An empty group around `point`, named so it can be renamed right away.
    func addGroup(at point: CGPoint? = nil) {
        var added: CanvasNode?
        edit("Add Group") { canvas in
            added = canvas.addNode(
                .group(label: nil, background: nil, backgroundStyle: nil),
                frame: placedFrame(size: CanvasNode.fileCardSize, centeredAt: point ?? viewCenter)
            )
        }
        guard let added else { return }
        selection = added.id
        beginEditing(.groupLabel(added.id))
    }

    /// A group around the selected cards, whose name is ready to type.
    func groupSelection() {
        var added: CanvasNode?
        edit("Group Cards") { canvas in
            added = canvas.group(selectedNodes)
        }
        guard let added else { return }
        selection = added.id
        beginEditing(.groupLabel(added.id))
    }

    private func cardSize(for file: VaultItem) -> CGSize {
        guard EmbedKind(file: file) == .image, let image = NSImage(contentsOf: file.url), image.size.width > 0, image.size.height > 0 else {
            return CanvasNode.fileCardSize
        }
        let scale = CanvasNode.fileCardSize.width / max(image.size.width, image.size.height)
        return CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    }

    // MARK: Changing the selection

    func selectAll() {
        guard let canvas = scene?.canvas else { return }
        selectedNodes = Set(canvas.nodes.map(\.id))
        selectedEdges = []
    }

    /// Delete or Backspace: the selected cards with their connections, and the selected connections.
    func removeSelection() {
        guard hasSelection else { return }
        let count = selectedNodes.count + selectedEdges.count
        edit(count == 1 ? (selectedEdges.isEmpty ? "Remove Card" : "Remove Connection") : "Remove Items") { canvas in
            canvas.remove(nodes: selectedNodes, edges: selectedEdges)
        }
    }

    /// Copies of the selected cards, and of what's inside the selected groups, a little down and to the right.
    func duplicateSelection() {
        var copies: [String: String] = [:]
        edit("Duplicate") { canvas in
            let step = Int(CanvasSnapping.gridSize) * 2
            copies = canvas.duplicate(canvas.nodesMoving(with: selectedNodes), offsetX: step, offsetY: step)
        }
        let selected = selectedNodes.compactMap { copies[$0] }
        if !selected.isEmpty {
            selectedNodes = Set(selected)
            selectedEdges = []
        }
    }

    /// The arrow keys: moves the selection a unit, or ten with Shift. Groups bring what's inside them.
    func nudgeSelection(x dx: Int, y dy: Int) {
        guard !selectedNodes.isEmpty else { return }
        edit("Move") { canvas in
            canvas.moveNodes(canvas.nodesMoving(with: selectedNodes), x: dx, y: dy)
        }
    }

    func setColor(_ color: CanvasColor?) {
        let ids = selectedNodes.union(selectedEdges)
        guard !ids.isEmpty else { return }
        edit("Set Color") { canvas in
            canvas.setColor(color, of: ids)
        }
    }

    /// The color the selection shares, for a check mark in the menu. `nil` when it has none, or several.
    var selectionColor: CanvasColor?? {
        guard let canvas = scene?.canvas else { return nil }
        let colors = canvas.nodes.filter { selectedNodes.contains($0.id) }.map(\.color)
            + canvas.edges.filter { selectedEdges.contains($0.id) }.map(\.color)
        guard let first = colors.first, colors.allSatisfy({ $0 == first }) else { return nil }
        return .some(first)
    }

    func setDirection(_ direction: CanvasEdgeDirection) {
        edit("Line Direction") { canvas in
            canvas.setDirection(direction, ofEdges: selectedEdges)
        }
    }

    func align(_ alignment: CanvasAlignment) {
        edit("Align") { canvas in canvas.align(selectedNodes, alignment) }
    }

    func distribute(_ axis: CanvasAxis) {
        edit("Distribute") { canvas in canvas.distribute(selectedNodes, along: axis) }
    }

    func arrange(_ arrangement: CanvasArrangement) {
        edit("Arrange") { canvas in canvas.arrange(selectedNodes, arrangement) }
    }

    /// The arrow keys with Option, and Canvas › Size: makes the selected cards wider or taller, from their top left.
    func resizeSelection(width dw: Int, height dh: Int) {
        guard !selectedNodes.isEmpty else { return }
        edit("Resize") { canvas in
            canvas.resizeNodes(selectedNodes, width: dw, height: dh)
        }
    }

    /// Connect To…, which needs no pointer: a connection from one node to another by the sides that face each
    /// other. It ends up selected, so its label, direction and color can be set from the keyboard as well.
    func connect(from id: String, to other: String) {
        var added: CanvasEdge?
        edit("Connect") { canvas in
            added = canvas.connect(from: id, to: other)
        }
        if let added { selectConnection(added.id) }
    }

    /// A node's connections, with the node at the other end of each, for Select Connection and VoiceOver.
    func connections(of id: String) -> [(edge: CanvasEdge, other: CanvasNode)] {
        guard let scene else { return [] }
        return scene.canvas.edges(of: id).compactMap { edge in
            let otherID = edge.from.node == id ? edge.to.node : edge.from.node
            return scene.node(withID: otherID).map { (edge, $0) }
        }
    }

    /// Selects a connection and moves it into view, as Tab does for a card.
    func selectConnection(_ id: String) {
        selectedNodes = []
        selectedEdges = [id]
        if let frame = selectionFrame {
            animate(to: viewport.revealing(frame, in: size, padding: Self.fitPadding))
        }
        if let edge = scene?.canvas.edge(withID: id) {
            AccessibilityNotification.Announcement(accessibilityTitle(of: edge)).post()
        }
    }

    /// What VoiceOver reads for a connection: the nodes at its ends and its label.
    func accessibilityTitle(of edge: CanvasEdge) -> String {
        let from = scene?.node(withID: edge.from.node)?.accessibilityTitle ?? edge.from.node
        let to = scene?.node(withID: edge.to.node)?.accessibilityTitle ?? edge.to.node
        let label = edge.label.map { ", \($0)" } ?? ""
        return "Connection from \(from) to \(to)\(label)"
    }

    var selectedEdge: CanvasEdge? {
        guard selectedNodes.isEmpty, selectedEdges.count == 1, let id = selectedEdges.first else { return nil }
        return scene?.canvas.edge(withID: id)
    }

    /// Selects the node at the other end of a connection and moves it into view. `near`, in canvas units, is
    /// where the connection was clicked: the end further from it is the other one. Without it, the end further
    /// from the middle of the view is.
    func followConnection(_ edge: CanvasEdge, near point: CGPoint?) {
        guard let scene, let from = scene.node(withID: edge.from.node), let to = scene.node(withID: edge.to.node),
              let curve = scene.canvas.curve(for: edge) else { return }
        let point = point ?? viewport.center
        let target = hypot(point.x - curve.fromAnchor.x, point.y - curve.fromAnchor.y)
            < hypot(point.x - curve.toAnchor.x, point.y - curve.toAnchor.y) ? to : from
        selection = target.id
        animate(to: CanvasViewport(center: CGPoint(x: target.frame.midX, y: target.frame.midY), zoom: viewport.zoom))
        AccessibilityNotification.Announcement(target.accessibilityTitle).post()
    }

    /// Jump to Group: frames the group and selects it.
    var groups: [CanvasNode] {
        (scene?.canvas.nodes ?? []).filter(\.isGroup).sorted { a, b in
            (a.labelText ?? "").localizedStandardCompare(b.labelText ?? "") == .orderedAscending
        }
    }

    // MARK: Content

    /// Points a file card at another file, the whole of it: a heading or block of the old file is dropped.
    func swapFile(of id: String, to file: VaultItem) {
        edit("Swap File") { canvas in
            canvas.setContent(.file(file.path, subpath: nil), ofNode: id)
        }
    }

    /// Change URL…: points a web page card at another address. A page loaded in the card goes back to its title,
    /// and a click loads the new one.
    func setAddress(of id: String, to address: String) {
        edit("Change URL") { canvas in
            canvas.setContent(.link(address), ofNode: id)
        }
        setLive(id, false)
    }

    /// `subpath` is `#Heading` or `#^block`, or `nil` for the whole note.
    func narrow(_ id: String, to subpath: String?) {
        guard case .file(let path, _)? = scene?.node(withID: id)?.content else { return }
        edit(subpath == nil ? "Show Whole Note" : "Narrow") { canvas in
            canvas.setContent(.file(path, subpath: subpath), ofNode: id)
        }
    }

    /// Turns a text card into a card for a new note named `name` that holds its text, where Obsidian's settings
    /// put new notes. Returns why it couldn't, for the sheet to show.
    func convertToFile(_ id: String, name: String) -> String? {
        guard let vault, let root = vault.root, case .text(let text)? = scene?.node(withID: id)?.content else {
            return "The card isn't a text card anymore."
        }
        let noteName: NewNoteName
        do {
            noteName = try NewNoteName(name, forbidding: NewNoteName.reservedCharactersOnMac)
        } catch {
            return error.localizedDescription
        }
        let path = noteName.path(in: vault.newNoteFolder)
        let url = root.appending(path: path)
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return "“\(noteName.name)” already exists in that folder."
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        } catch {
            return "Couldn't create “\(noteName.name)”: \(error.localizedDescription)"
        }
        vault.reloadTree()
        edit("Convert to File") { canvas in
            canvas.setContent(.file(path, subpath: nil), ofNode: id)
        }
        return nil
    }

    func setBackground(of id: String, to path: String?) {
        guard case .group(let label, _, let style)? = scene?.node(withID: id)?.content else { return }
        edit(path == nil ? "Remove Background" : "Set Background") { canvas in
            canvas.setContent(.group(label: label, background: path, backgroundStyle: path == nil ? nil : style), ofNode: id)
        }
    }

    func setBackgroundStyle(of id: String, to style: CanvasBackgroundStyle) {
        guard case .group(let label, let background, _)? = scene?.node(withID: id)?.content else { return }
        edit("Background Style") { canvas in
            // Cover is the default, which Obsidian leaves out of the file.
            canvas.setContent(.group(label: label, background: background, backgroundStyle: style == .cover ? nil : style), ofNode: id)
        }
    }

    // MARK: Editing in place

    /// Whether a text card's Markdown is being edited, which the Format menu works on.
    var isEditingCard: Bool {
        if case .card? = editing { true } else { false }
    }

    /// Starts editing a text card, a connection's label or a group's name in place. A text card's caret goes to
    /// `point`, where a double-click landed, or else to the start of the text, as in Obsidian.
    func beginEditing(_ target: CanvasEditTarget, at point: CGPoint? = nil) {
        endEditing()
        guard isEditable, let canvas = document.canvas else { return }
        caretPoint = point
        switch target {
        case .card(let id):
            guard case .text? = canvas.node(withID: id)?.content else { return }
            selection = id
        case .edgeLabel(let id):
            guard let edge = canvas.edge(withID: id) else { return }
            labelDraft = edge.label ?? ""
            selectedNodes = []
            selectedEdges = [id]
        case .groupLabel(let id):
            guard case .group(let label, _, _)? = canvas.node(withID: id)?.content else { return }
            labelDraft = label ?? ""
            selection = id
        }
        canvasBeforeEditing = canvas
        editing = target
    }

    /// A text card's Markdown as it's typed. It goes into the canvas, and saves, at once, while Undo waits for
    /// the edit to end to take it back in one step.
    func updateEditingText(_ text: String) {
        guard case .card(let id)? = editing, var canvas = document.canvas else { return }
        guard case .text(let current)? = canvas.node(withID: id)?.content, current != text else { return }
        canvas.setContent(.text(text), ofNode: id)
        document.update(canvas)
        refreshScene()
    }

    /// Ends the edit in place. A label or group name is written unless `committing` is off, as with Escape.
    /// `returningFocus` gives the board the keyboard back, which an edit that ended because the keyboard went
    /// elsewhere, like the sidebar, leaves where it went.
    func endEditing(committing: Bool = true, returningFocus: Bool = true) {
        guard let target = editing else { return }
        if case .card = target {
            // Text left in a table cell goes in while the card still takes edits.
            cardEditor?.commitPendingEdits()
        }
        editing = nil
        let before = canvasBeforeEditing
        canvasBeforeEditing = nil
        switch target {
        case .card:
            if let before, let canvas = document.canvas, canvas != before {
                registerUndo("Edit Text", restoring: before)
            }
        case .edgeLabel(let id):
            if committing {
                let label = labelDraft
                edit("Edit Label") { canvas in canvas.setLabel(label, ofEdge: id) }
            }
        case .groupLabel(let id):
            if committing, case .group(_, let background, let style)? = document.canvas?.node(withID: id)?.content {
                let label = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                edit("Rename Group") { canvas in
                    canvas.setContent(.group(label: label.isEmpty ? nil : label, background: background, backgroundStyle: style), ofNode: id)
                }
            }
        }
        if returningFocus { requestFocus() }
    }

    /// Where the edit in place shows, in view points: over the card, at the label's place on the connection, or
    /// over the group's name.
    var editingFrame: CGRect? {
        guard let editing, let scene else { return nil }
        switch editing {
        case .card(let id):
            return scene.node(withID: id).map { viewport.viewRect($0.frame, in: size) }
        case .edgeLabel(let id):
            guard let edge = scene.canvas.edge(withID: id), let curve = scene.canvas.curve(for: edge) else { return nil }
            let center = viewport.viewPoint(curve.midpoint, in: size)
            return CGRect(x: center.x - 110, y: center.y - 14, width: 220, height: 28)
        case .groupLabel(let id):
            guard let group = scene.node(withID: id) else { return nil }
            let height = CanvasMetrics.groupLabelHeight(zoom: viewport.zoom)
            let label = CGRect(x: CGFloat(group.x), y: CGFloat(group.y) - height, width: CGFloat(group.width), height: height)
            let rect = viewport.viewRect(label, in: size)
            return CGRect(x: rect.minX, y: rect.maxY - 28, width: max(min(rect.width, 320), 160), height: 28)
        }
    }

    // MARK: Hit testing for editing

    /// How close to a side's middle, in points, the pointer has to be to grab a connection handle, on a card big
    /// enough on screen.
    static let handleRadius: CGFloat = 8
    /// How close to a card's border, in points, the pointer has to be to resize it, on a card big enough on
    /// screen. `CanvasHandle.reach` narrows it on a small one.
    static let resizeTolerance: CGFloat = 5

    /// The nodes that show their connection handles: the one under the pointer and a lone selected one.
    var nodesWithHandles: [CanvasNode] {
        guard isEditable, let scene, gesture == nil || pendingConnection != nil else { return [] }
        let ids = [hovered, selection].compactMap { $0 }
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }.compactMap { scene.node(withID: $0) }
    }

    /// Where a connection handle sits, in view points: on the middle of the side.
    func handlePoint(of node: CanvasNode, side: CanvasSide) -> CGPoint {
        viewport.viewPoint(node.anchor(on: side), in: size)
    }

    /// How close to a node's handle, in view points, a press grabs it. Smaller on a card that's small on screen,
    /// so the handles leave its middle free to move it.
    func handleRadius(of node: CanvasNode) -> CGFloat {
        CanvasHandle.reach(Self.handleRadius, zoom: viewport.zoom, in: node.frame) * viewport.zoom
    }

    /// The connection handle under a point of the board.
    func connectionHandle(atViewPoint point: CGPoint) -> (node: CanvasNode, side: CanvasSide)? {
        for node in nodesWithHandles {
            let radius = handleRadius(of: node)
            for side in CanvasSide.allCases {
                let handle = handlePoint(of: node, side: side)
                if hypot(point.x - handle.x, point.y - handle.y) <= radius {
                    return (node, side)
                }
            }
        }
        return nil
    }

    /// The side or corner of the topmost card or group under a point of the board, where a drag resizes it. A
    /// card that shows a web page resizes from its border too.
    func resizeHandle(atViewPoint point: CGPoint) -> (node: CanvasNode, handle: CanvasHandle)? {
        guard isEditable, let scene else { return nil }
        let canvasPoint = canvasPoint(point)
        // Selected cards are on top, then the rest from the top of the stack.
        let ordered = scene.nodes.filter { selectedNodes.contains($0.id) && !$0.isGroup }.reversed()
            + scene.nodes.filter { !selectedNodes.contains($0.id) || $0.isGroup }.reversed()
        for node in ordered {
            let tolerance = CanvasHandle.reach(Self.resizeTolerance, zoom: viewport.zoom, in: node.frame)
            guard node.frame.insetBy(dx: -tolerance, dy: -tolerance).contains(canvasPoint) else { continue }
            guard let handle = CanvasHandle.at(canvasPoint, of: node.frame, tolerance: tolerance) else {
                // Inside a card, away from its border: the card takes the click. A group lets cards over it be found.
                if node.isGroup { continue }
                return nil
            }
            return (node, handle)
        }
        return nil
    }

    /// The group whose empty space is under a point of the board, where a press selects and drags the group.
    func group(atViewPoint point: CGPoint) -> CanvasNode? {
        let canvasPoint = canvasPoint(point)
        return scene?.nodes.last { $0.isGroup && $0.frame.contains(canvasPoint) }
    }

    /// The connection under a point of the board, within a few points of its line.
    func edge(atViewPoint point: CGPoint) -> CanvasEdge? {
        scene?.canvas.edge(at: canvasPoint(point), tolerance: 6 / viewport.zoom)
    }

    // MARK: Gestures

    private var snapping: CanvasSnapping {
        CanvasSnapping(toGrid: snapsToGrid, toObjects: snapsToObjects, tolerance: 8 / viewport.zoom)
    }

    /// A press on a card, a group's empty space or a label. Shift adds the node to the selection or takes it
    /// out. Without Shift, a node already selected keeps the rest of the selection, so they can move together.
    func press(_ node: CanvasNode, atViewPoint point: CGPoint, shift: Bool) {
        let wasSelected = selectedNodes.contains(node.id)
        if shift {
            if wasSelected {
                selectedNodes.remove(node.id)
                gesture = nil
                return
            }
            selectedNodes.insert(node.id)
        } else if !wasSelected {
            selection = node.id
        }
        gesture = .press(node: node.id, start: point, wasSelected: wasSelected && !shift)
    }

    func beginResize(_ node: CanvasNode, handle: CanvasHandle, atViewPoint point: CGPoint) {
        guard let canvas = document.canvas else { return }
        selection = node.id
        gesture = .resize(node: node.id, handle: handle, start: canvasPoint(point), frame: node.frame, base: canvas)
    }

    func beginMarquee(atViewPoint point: CGPoint, adding: Bool) {
        if !adding { selection = nil }
        gesture = .marquee(start: canvasPoint(point), base: adding ? selectedNodes : [])
    }

    func beginConnection(from node: CanvasNode, side: CanvasSide, atViewPoint point: CGPoint) {
        gesture = .connect(from: node.id, side: side)
        pendingConnection = CanvasPendingConnection(from: node.id, side: side, point: canvasPoint(point))
    }

    /// Follows the pointer during a drag. Shift keeps a move on one axis, or a resize at its ratio, and Option
    /// starts a move with copies. `snaps` is off while Space is held.
    func continueGesture(toViewPoint point: CGPoint, shift: Bool, option: Bool, snaps: Bool) {
        guard let gesture else { return }
        switch gesture {
        case .press(let id, let start, _):
            // A few points of slack, so a click with a shaky hand stays a click.
            guard hypot(point.x - start.x, point.y - start.y) > 3, isEditable else { return }
            beginMove(of: id, fromViewPoint: start, duplicating: option)
            continueGesture(toViewPoint: point, shift: shift, option: option, snaps: snaps)
        case .move(let move):
            let current = canvasPoint(point)
            var translation = CGSize(width: current.x - move.start.x, height: current.y - move.start.y)
            if shift {
                if abs(translation.width) > abs(translation.height) { translation.height = 0 } else { translation.width = 0 }
            }
            if snaps {
                let snapped = snapping.move(move.bounds, by: translation, among: move.others)
                // A move held to one axis snaps only along it.
                translation = CGSize(
                    width: shift && translation.width == 0 ? 0 : snapped.translation.width,
                    height: shift && translation.height == 0 ? 0 : snapped.translation.height
                )
                guides = snapped.guides
            } else {
                guides = []
            }
            var canvas = move.base
            canvas.moveNodes(move.moving, x: Int(translation.width.rounded()), y: Int(translation.height.rounded()))
            document.update(canvas, saving: false)
            refreshScene()
        case .resize(let id, let handle, let start, let frame, let base):
            let current = canvasPoint(point)
            let translation = CGSize(width: current.x - start.x, height: current.y - start.y)
            var resized = handle.resizing(frame, by: translation, keepingRatio: shift, minimum: CanvasNode.minimumSize)
            if snaps && !shift {
                let others = base.nodes.filter { $0.id != id }.map(\.frame)
                let snapped = snapping.resize(resized, by: handle, among: others, minimum: CanvasNode.minimumSize)
                resized = snapped.frame
                guides = snapped.guides
            } else {
                guides = []
            }
            var canvas = base
            canvas.setFrame(resized, ofNode: id)
            document.update(canvas, saving: false)
            refreshScene()
        case .marquee(let start, let base):
            let current = canvasPoint(point)
            let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
            marquee = rect
            let boxed = Set(scene?.canvas.nodes(selectedBy: rect).map(\.id) ?? [])
            let selected = base.union(boxed)
            if selected != selectedNodes { selectedNodes = selected }
            if !selectedEdges.isEmpty { selectedEdges = [] }
        case .connect:
            let current = canvasPoint(point)
            let target = scene?.canvas.node(at: current).flatMap { node in
                node.id == pendingConnection?.from ? nil : (node: node.id, side: node.side(nearest: current))
            }
            pendingConnection?.point = current
            pendingConnection?.target = target
        }
    }

    /// What a press that ends turned out to be.
    enum GestureEnd {
        /// A click on a node, with whether it was selected before. A click on a selected card goes on to what's in
        /// the card, like a link.
        case click(node: String, wasSelected: Bool)
        case other
    }

    @discardableResult
    func endGesture(atViewPoint point: CGPoint) -> GestureEnd {
        guard let gesture else { return .other }
        self.gesture = nil
        guides = []
        switch gesture {
        case .press(let id, _, let wasSelected):
            return .click(node: id, wasSelected: wasSelected)
        case .move(let move):
            if move.base != move.before, document.canvas == move.base {
                // Copies that snapped back to where they started would sit exactly on the originals, out of sight.
                document.update(move.before, saving: false)
                refreshScene()
                selectedNodes = move.selectionBefore
            } else {
                finishDrag(from: move.before, actionName: move.actionName)
            }
        case .resize(_, _, _, _, let base):
            finishDrag(from: base, actionName: "Resize")
        case .marquee:
            marquee = nil
        case .connect(let from, let side):
            let pending = pendingConnection
            pendingConnection = nil
            let current = canvasPoint(point)
            if let target = pending?.target {
                var added: CanvasEdge?
                edit("Connect") { canvas in
                    added = canvas.connect(from: from, side: side, to: target.node, side: target.side)
                }
                if let added {
                    selectedNodes = []
                    selectedEdges = [added.id]
                }
            } else if let source = scene?.node(withID: from), !source.frame.contains(current),
                      hypot(current.x - source.anchor(on: side).x, current.y - source.anchor(on: side).y) * viewport.zoom > Self.handleRadius {
                // Dropped on empty canvas, a little way out: a new card there, connected and ready to type in.
                var added: CanvasNode?
                edit("Add Card") { canvas in
                    added = canvas.connectToNewCard(from: from, side: side, at: current)?.node
                }
                if let added {
                    selection = added.id
                    beginEditing(.card(added.id))
                }
            }
        }
        return .other
    }

    /// Lets go of a drag that never moved, as when the mouse goes up outside the window.
    func cancelGesture() {
        if case .move(let move) = gesture {
            document.update(move.before, saving: false)
            refreshScene()
        } else if case .resize(_, _, _, _, let base) = gesture {
            document.update(base, saving: false)
            refreshScene()
        }
        gesture = nil
        guides = []
        marquee = nil
        pendingConnection = nil
    }

    private func beginMove(of id: String, fromViewPoint start: CGPoint, duplicating: Bool) {
        guard var canvas = document.canvas else { return }
        let before = canvas
        if !selectedNodes.contains(id) { selection = id }
        let selectionBefore = selectedNodes
        var moving = canvas.nodesMoving(with: selectedNodes)
        if duplicating {
            let copies = canvas.duplicate(moving)
            moving = Set(copies.values)
            selectedNodes = Set(selectedNodes.compactMap { copies[$0] })
            selectedEdges = []
        }
        let bounds = canvas.frame(of: moving) ?? .zero
        let others = canvas.nodes.filter { !moving.contains($0.id) }.map(\.frame)
        gesture = .move(CanvasMove(
            start: canvasPoint(start), base: canvas, before: before, selectionBefore: selectionBefore,
            moving: moving, bounds: bounds, others: others,
            actionName: duplicating ? "Duplicate" : (moving.count == 1 ? "Move Card" : "Move Cards")
        ))
    }

    /// A drag that moved or resized cards becomes one step to undo, and the canvas saves.
    private func finishDrag(from before: CanvasFile, actionName: String) {
        guard let canvas = document.canvas else { return }
        guard canvas != before else { return }
        document.update(canvas)
        registerUndo(actionName, restoring: before)
    }

    // MARK: Dropping files

    /// Adds cards for files and web pages dropped on the board at a point of it.
    func drop(_ urls: [URL], atViewPoint point: CGPoint) -> Bool {
        addCards(for: urls, at: canvasPoint(point))
    }

    /// Adds cards for files and web pages at `canvasPoint`, in canvas units. Files from outside the vault are
    /// copied into the folder Obsidian's settings give attachments, and a vault folder adds the files in it. A
    /// folder from outside the vault isn't copied, since it could hold any number of files.
    @discardableResult
    func addCards(for urls: [URL], at canvasPoint: CGPoint, actionName: String? = nil) -> Bool {
        guard isEditable, let vault, let root = vault.root else { return false }
        // Vault paths, since a file copied in is in the tree only after it's scanned again.
        var paths: [String] = []
        var pages: [String] = []
        var outsideFolders: [String] = []
        var copied = false
        for dropped in CanvasDrop.sort(urls, vaultRoot: root, isFolder: Self.isFolder) {
            switch dropped {
            case .vaultFile(let path):
                paths.append(path)
            case .vaultFolder(let path):
                if let folder = vault.tree.item(atPath: path) {
                    paths += (folder.children ?? []).allFiles.map(\.path)
                }
            case .outsideFile(let url):
                if let imported = importAttachment(url, into: root) {
                    copied = true
                    paths.append(imported)
                }
            case .outsideFolder(let url):
                outsideFolders.append(url.lastPathComponent)
            case .webPage(let address):
                pages.append(address)
            }
        }
        if copied { vault.reloadTree() }
        if !outsideFolders.isEmpty {
            let names = outsideFolders.map { "“\($0)”" }.formatted(.list(type: .and))
            vault.errorMessage = "\(names) \(outsideFolders.count == 1 ? "is a folder" : "are folders") from outside the vault, so nothing was copied. Drag the files you want instead."
        }
        // A card names a file, never a folder.
        let files = paths.compactMap { vault.tree.item(atPath: $0) }.filter { $0.kind != .folder }
        guard !files.isEmpty || !pages.isEmpty else { return false }
        if !files.isEmpty { addFileCards(files, at: canvasPoint, actionName: actionName) }
        for (index, page) in pages.enumerated() {
            addWebPage(page, at: CGPoint(x: canvasPoint.x + CGFloat(index) * 40, y: canvasPoint.y + CGFloat(index) * 40), actionName: actionName)
        }
        return true
    }

    private static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    /// Copies a file from outside the vault into the attachment folder, under a name no file has there yet.
    /// Returns its vault path.
    private func importAttachment(_ url: URL, into root: URL) -> String? {
        let folder = CanvasAttachments.folder(setting: AppSettings(vault: root).attachmentFolderPath, canvasPath: item.path)
        let folderURL = folder.isEmpty ? root : root.appending(path: folder)
        let name = CanvasAttachments.availableName(for: url.lastPathComponent) { candidate in
            FileManager.default.fileExists(atPath: folderURL.appending(path: candidate).path(percentEncoded: false))
        }
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: folderURL.appending(path: name))
        } catch {
            vault?.errorMessage = "Couldn't copy “\(url.lastPathComponent)” into the vault: \(error.localizedDescription)"
            return nil
        }
        return folder.isEmpty ? name : "\(folder)/\(name)"
    }
}
