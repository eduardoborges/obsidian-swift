import AppKit
import SwiftUI
import VaultKit
import WebKit

/// The board's pointer and key handling, which SwiftUI has no API for: scrolling pans, a pinch, ⌘-scroll or
/// Space-scroll zooms, Space-dragging or a middle-button drag pans, ⇧1 zooms to fit and ⇧2 to the selection.
/// While the canvas can be edited, a drag moves cards, resizes them from their border, connects them from a
/// side's handle or draws a selection box on empty canvas. Read-only, dragging empty canvas pans.
///
/// Scrolling over a card pans too, unless the card is selected and its content is taller than the card: then
/// the content scrolls, as in Obsidian. So the board sees events before the cards do, through a local event
/// monitor, and passes on the ones that belong to a card.
struct CanvasInput: NSViewRepresentable {
    let viewer: CanvasViewer
    let vault: VaultModel

    func makeNSView(context: Context) -> CanvasInputView {
        CanvasInputView()
    }

    func updateNSView(_ view: CanvasInputView, context: Context) {
        view.viewer = viewer
        view.vault = vault
    }

    static func dismantleNSView(_ view: CanvasInputView, coordinator: ()) {
        view.stop()
    }
}

/// Sits behind the board at its size and never takes a click itself.
final class CanvasInputView: NSView {
    weak var viewer: CanvasViewer?
    weak var vault: VaultModel?

    #if DEBUG
    /// The board on screen, so `EditorDriver` can send it events.
    static weak var current: CanvasInputView?
    #endif

    private var monitor: Any?
    /// The point a drag that pans the board last reached.
    private var panAnchor: CGPoint?
    /// The press that started a gesture on a card, sent on to the card if the gesture ends as a plain click.
    private var pressEvent: NSEvent?
    private var hoverArea: NSTrackingArea?
    private var showsResizeCursor = false
    private var isSpaceDown = false
    private var pushedCursors = 0
    /// Where the current scroll gesture goes, decided when it starts so its momentum follows.
    private var scrollTarget = ScrollTarget.elsewhere
    private var magnifiesBoard = false

    private enum ScrollTarget {
        case board, card, elsewhere
    }

    private static let spaceKey: UInt16 = 49
    private static let oneKey: UInt16 = 18
    private static let twoKey: UInt16 = 19

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stop()
        } else if monitor == nil {
            let mask: NSEvent.EventTypeMask = [
                .scrollWheel, .magnify, .smartMagnify, .keyDown, .keyUp,
                .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown,
                .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            ]
            monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
            #if DEBUG
            Self.current = self
            #endif
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        panAnchor = nil
        pressEvent = nil
        viewer?.cancelGesture()
        isSpaceDown = false
        popCursors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    /// Shows the connection handles of the card under the pointer, and a resize cursor over a card's border.
    override func mouseMoved(with event: NSEvent) {
        guard let viewer, panAnchor == nil, !isSpaceDown, viewer.gesture == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        let hovered = isOnBoard(point) && viewer.isEditable ? hoveredNode(at: point, viewer) : nil
        if viewer.hovered != hovered { viewer.hovered = hovered }
        if isOnBoard(point), viewer.connectionHandle(atViewPoint: point) != nil {
            NSCursor.crosshair.set()
            showsResizeCursor = true
        } else if isOnBoard(point), let (_, handle) = viewer.resizeHandle(atViewPoint: point) {
            Self.cursor(for: handle).set()
            showsResizeCursor = true
        } else if showsResizeCursor {
            NSCursor.arrow.set()
            showsResizeCursor = false
        }
    }

    override func mouseExited(with event: NSEvent) {
        viewer?.hovered = nil
        if showsResizeCursor {
            NSCursor.arrow.set()
            showsResizeCursor = false
        }
    }

    /// The card under the point, or the group whose empty space or label it's on.
    private func hoveredNode(at point: CGPoint, _ viewer: CanvasViewer) -> String? {
        if let handle = viewer.connectionHandle(atViewPoint: point) { return handle.node.id }
        return (viewer.card(atViewPoint: point) ?? viewer.label(atViewPoint: point) ?? viewer.group(atViewPoint: point))?.id
    }

    private static func cursor(for handle: CanvasHandle) -> NSCursor {
        let position: NSCursor.FrameResizePosition = switch handle {
        case .top: .top
        case .right: .right
        case .bottom: .bottom
        case .left: .left
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
        return NSCursor.frameResize(position: position, directions: .all)
    }

    /// Returns the event for the app to handle as usual, or `nil` when the board used it.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        return route(event, at: convert(event.locationInWindow, from: nil))
    }

    /// Handles an event at `point`, in the board's coordinates from its top left. `handle` calls it for the
    /// window's events, and the debug driver for scroll events it makes, which belong to no window.
    func route(_ event: NSEvent, at point: CGPoint) -> NSEvent? {
        guard let viewer, let vault, let window, window.attachedSheet == nil, !vault.isShowingQuickOpen, vault.commandPalette == nil else {
            return event
        }
        // A key-up the window missed, as when Space was let go in another app.
        if isSpaceDown, !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(Self.spaceKey)) {
            isSpaceDown = false
            popCursors()
        }

        switch event.type {
        case .scrollWheel:
            return scroll(event, at: point, viewer)
        case .magnify:
            if event.phase == .began || event.phase.isEmpty {
                magnifiesBoard = isOnBoard(point)
            }
            guard magnifiesBoard else { return event }
            viewer.zoom(by: 1 + event.magnification, at: point)
            return nil
        case .smartMagnify:
            guard isOnBoard(point) else { return event }
            viewer.smartZoom(at: point)
            return nil
        case .leftMouseDown, .otherMouseDown:
            return mouseDown(event, at: point, viewer)
        case .leftMouseDragged, .otherMouseDragged:
            if let panAnchor {
                viewer.pan(by: CGSize(width: point.x - panAnchor.x, height: point.y - panAnchor.y))
                self.panAnchor = point
                return nil
            }
            guard viewer.gesture != nil else { return event }
            let flags = event.modifierFlags
            viewer.continueGesture(toViewPoint: point, shift: flags.contains(.shift), option: flags.contains(.option), snaps: !isSpaceDown)
            return nil
        case .leftMouseUp, .otherMouseUp:
            if panAnchor != nil {
                panAnchor = nil
                popCursors()
                if isSpaceDown { pushCursor(.openHand) }
                return nil
            }
            guard viewer.gesture != nil else { return event }
            let press = pressEvent
            pressEvent = nil
            let end = viewer.endGesture(atViewPoint: point)
            // A plain click on a card that was already selected goes on to what's in the card, like a link or a
            // button. Sent to the window, it skips this monitor.
            if case .click(_, true) = end, let press, press.clickCount == 1,
               press.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control]) {
                window.sendEvent(press)
                window.sendEvent(event)
            }
            return nil
        case .rightMouseDown:
            return contextMenu(event, at: point, viewer)
        case .keyDown:
            return keyDown(event, viewer)
        case .keyUp:
            guard event.keyCode == Self.spaceKey, isSpaceDown else { return event }
            isSpaceDown = false
            if panAnchor == nil { popCursors() }
            return nil
        default:
            return event
        }
    }

    private func scroll(_ event: NSEvent, at point: CGPoint, _ viewer: CanvasViewer) -> NSEvent? {
        // A mouse wheel has no phases, so each of its events decides on its own.
        let startsGesture = event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty)
        if startsGesture {
            if !isOnBoard(point) {
                scrollTarget = .elsewhere
            } else if !zooms(event), let selected = viewer.selectedNode, viewer.scrollsContent(selected),
                      selected.frame.contains(viewer.canvasPoint(point)) {
                scrollTarget = .card
            } else {
                scrollTarget = .board
            }
        }
        guard scrollTarget == .board else { return event }

        // A wheel reports lines rather than points.
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if zooms(event) {
            viewer.zoom(by: exp(event.scrollingDeltaY * scale * 0.01), at: point)
        } else {
            viewer.pan(by: CGSize(width: event.scrollingDeltaX * scale, height: event.scrollingDeltaY * scale))
        }
        return nil
    }

    private func zooms(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(.command) || isSpaceDown
    }

    private func mouseDown(_ event: NSEvent, at point: CGPoint, _ viewer: CanvasViewer) -> NSEvent? {
        guard isOnBoard(point) else {
            // A press on the bar that adds cards or on the zoom controls ends an edit in place, in an event of its
            // own, so Undo takes back the typing and the button's change one at a time.
            if bounds.contains(point), viewer.editing != nil { viewer.endEditing() }
            return event
        }
        let isMiddle = event.type == .otherMouseDown && event.buttonNumber == 2
        guard event.type == .leftMouseDown || isMiddle else { return event }

        // A click in what's being edited stays there. Anywhere else ends the edit first.
        if viewer.editing != nil {
            if let frame = viewer.editingFrame, frame.contains(point) { return event }
            viewer.endEditing()
        }

        let card = viewer.card(atViewPoint: point)
        // A page loaded in a card keeps the keyboard the click gives it, so its fields take typing.
        if !(card.map(viewer.showsPage) ?? false) {
            viewer.requestFocus()
        }
        // Control-click opens the context menu, as a right click does.
        if event.modifierFlags.contains(.control), !isMiddle {
            return contextMenu(event, at: point, viewer)
        }
        if isSpaceDown || isMiddle {
            beginPan(at: point)
            return nil
        }
        let shift = event.modifierFlags.contains(.shift)
        if viewer.isEditable {
            if let (node, side) = viewer.connectionHandle(atViewPoint: point) {
                viewer.beginConnection(from: node, side: side, atViewPoint: point)
                return nil
            }
            if let (node, handle) = viewer.resizeHandle(atViewPoint: point) {
                viewer.beginResize(node, handle: handle, atViewPoint: point)
                return nil
            }
        }
        if let card {
            return cardMouseDown(event, on: card, at: point, viewer)
        }
        if let labeled = viewer.label(atViewPoint: point) {
            // A link card's label opens its page in the browser, as in Obsidian, rather than loading it in the card.
            if event.modifierFlags.contains(.command) || (event.clickCount == 2 && labeled.isLink) {
                viewer.selection = labeled.id
                viewer.open(labeled)
            } else if event.clickCount == 2 {
                viewer.selection = labeled.id
                if labeled.isGroup, viewer.isEditable {
                    viewer.beginEditing(.groupLabel(labeled.id))
                } else {
                    viewer.activate(labeled)
                }
            } else {
                viewer.press(labeled, atViewPoint: point, shift: shift)
            }
            return nil
        }
        if let edge = viewer.edge(atViewPoint: point) {
            if shift {
                if viewer.selectedEdges.contains(edge.id) { viewer.selectedEdges.remove(edge.id) } else { viewer.selectedEdges.insert(edge.id) }
            } else {
                viewer.selectedNodes = []
                viewer.selectedEdges = [edge.id]
            }
            if event.clickCount == 2, viewer.isEditable {
                viewer.beginEditing(.edgeLabel(edge.id))
            }
            return nil
        }
        // Empty canvas, or a group's empty space: a double-click adds a text card there, as in Obsidian.
        if event.clickCount == 2, viewer.isEditable {
            viewer.addTextCard(at: viewer.canvasPoint(point))
            return nil
        }
        // A group's empty space drags the group, or with Shift draws a selection box, as empty canvas does.
        if viewer.isEditable, !shift, let group = viewer.group(atViewPoint: point) {
            viewer.press(group, atViewPoint: point, shift: false)
            return nil
        }
        if viewer.isEditable {
            viewer.beginMarquee(atViewPoint: point, adding: shift)
            return nil
        }
        viewer.selection = nil
        beginPan(at: point)
        return nil
    }

    /// A press on a card. Read-only, the card gets the click too, so links and buttons in it work at once. While
    /// editing, the press selects the card and may turn into a drag: a click on a card that was already
    /// selected goes on to the card when the mouse comes up.
    private func cardMouseDown(_ event: NSEvent, on card: CanvasNode, at point: CGPoint, _ viewer: CanvasViewer) -> NSEvent? {
        if event.clickCount == 2 {
            viewer.selection = card.id
            switch card.content {
            case .text where viewer.isEditable:
                viewer.beginEditing(.card(card.id), at: point)
                return nil
            case .file:
                viewer.open(card)
                return nil
            default:
                if !viewer.isEditable { return event }
                viewer.activate(card)
                return nil
            }
        }
        // A web page in the card, and a scroll bar, keep the mouse.
        if !viewer.isEditable || viewer.showsPage(card) || isOnScroller(event) {
            viewer.selection = card.id
            return event
        }
        viewer.press(card, atViewPoint: point, shift: event.modifierFlags.contains(.shift))
        pressEvent = viewer.gesture == nil ? nil : event
        return nil
    }

    /// Whether the event lands on a scroll bar, in a card that scrolls.
    private func isOnScroller(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView else { return false }
        return content.hitTest(content.convert(event.locationInWindow, from: nil)) is NSScroller
    }

    /// The context menu for what's under the point: the selection, a connection or the empty canvas. It's built
    /// here, after the selection changes, so it shows what the click picked rather than what was selected before.
    private func contextMenu(_ event: NSEvent, at point: CGPoint, _ viewer: CanvasViewer) -> NSEvent? {
        guard isOnBoard(point) else { return event }
        if viewer.editing != nil {
            if let frame = viewer.editingFrame, frame.contains(point) { return event }
            viewer.endEditing()
        }
        let card = viewer.card(atViewPoint: point)
        // A page loaded in a card has its own menu.
        if let card, viewer.showsPage(card) { return event }
        let menu: NSMenu
        if let node = card ?? viewer.label(atViewPoint: point) {
            if !viewer.selectedNodes.contains(node.id) { viewer.selection = node.id }
            menu = NSHostingMenu(rootView: CanvasSelectionMenu(viewer: viewer))
        } else if let edge = viewer.edge(atViewPoint: point) {
            viewer.selectedNodes = []
            viewer.selectedEdges = [edge.id]
            menu = NSHostingMenu(rootView: CanvasEdgeMenu(viewer: viewer, edge: edge, clickPoint: viewer.canvasPoint(point)))
        } else if let group = viewer.group(atViewPoint: point) {
            if !viewer.selectedNodes.contains(group.id) { viewer.selection = group.id }
            menu = NSHostingMenu(rootView: CanvasSelectionMenu(viewer: viewer))
        } else {
            viewer.selection = nil
            menu = NSHostingMenu(rootView: CanvasBoardMenu(viewer: viewer, point: viewer.canvasPoint(point)))
        }
        viewer.requestFocus()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        return nil
    }

    private func keyDown(_ event: NSEvent, _ viewer: CanvasViewer) -> NSEvent? {
        guard !isTyping else { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        switch (event.keyCode, flags) {
        case (Self.spaceKey, []):
            guard viewer.boardHasFocus, let window, isOnBoard(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else {
                return event
            }
            if !isSpaceDown {
                isSpaceDown = true
                if panAnchor == nil { pushCursor(.openHand) }
            }
            return nil
        // By key position, like Obsidian, so ⇧1 works whatever the layout puts on that key.
        case (Self.oneKey, [.shift]) where viewer.boardHasFocus:
            viewer.zoomToFit()
            return nil
        case (Self.twoKey, [.shift]) where viewer.boardHasFocus:
            viewer.zoomToSelection()
            return nil
        case (_, [.command]) where event.charactersIgnoringModifiers == "=":
            // The menu's Zoom In is ⌘+, which takes Shift on most layouts. ⌘= does the same, as in Safari.
            viewer.zoomIn()
            return nil
        default:
            return event
        }
    }

    /// Text fields and web pages keep their keys.
    private var isTyping: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder is NSText { return true }
        var view = responder as? NSView
        while let current = view {
            if current is WKWebView { return true }
            view = current.superview
        }
        return false
    }

    private func beginPan(at point: CGPoint) {
        panAnchor = point
        popCursors()
        pushCursor(.closedHand)
    }

    /// On the board and not on its floating controls or the bar that adds cards.
    private func isOnBoard(_ point: CGPoint) -> Bool {
        guard let viewer else { return bounds.contains(point) }
        return bounds.contains(point) && !viewer.controlsFrame.contains(point) && !viewer.toolbarFrame.contains(point)
    }

    private func pushCursor(_ cursor: NSCursor) {
        cursor.push()
        pushedCursors += 1
    }

    private func popCursors() {
        while pushedCursors > 0 {
            NSCursor.pop()
            pushedCursors -= 1
        }
    }
}
