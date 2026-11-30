import AppKit
import SwiftUI
import WebKit

/// The board's pointer and key handling, which SwiftUI has no API for: scrolling pans, a pinch, ⌘-scroll or
/// Space-scroll zooms, dragging empty canvas, Space-dragging or a middle-button drag pans, ⇧1 zooms to fit and
/// ⇧2 to the selection.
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
                .leftMouseDown, .leftMouseDragged, .leftMouseUp,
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
        isSpaceDown = false
        popCursors()
    }

    /// Returns the event for the app to handle as usual, or `nil` when the board used it.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        return route(event, at: convert(event.locationInWindow, from: nil))
    }

    /// Handles an event at `point`, in the board's coordinates from its top left. `handle` calls it for the
    /// window's events, and the debug driver for scroll events it makes, which belong to no window.
    func route(_ event: NSEvent, at point: CGPoint) -> NSEvent? {
        guard let viewer, let vault, let window, window.attachedSheet == nil, !vault.isShowingQuickOpen else { return event }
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
            guard let panAnchor else { return event }
            viewer.pan(by: CGSize(width: point.x - panAnchor.x, height: point.y - panAnchor.y))
            self.panAnchor = point
            return nil
        case .leftMouseUp, .otherMouseUp:
            guard panAnchor != nil else { return event }
            panAnchor = nil
            popCursors()
            if isSpaceDown { pushCursor(.openHand) }
            return nil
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
        guard isOnBoard(point) else { return event }
        let isMiddle = event.type == .otherMouseDown && event.buttonNumber == 2
        guard event.type == .leftMouseDown || isMiddle else { return event }

        let card = viewer.card(atViewPoint: point)
        // A page loaded in a card keeps the keyboard the click gives it, so its fields take typing.
        if !(card.map(viewer.showsPage) ?? false) {
            viewer.requestFocus()
        }
        // Control-click opens the context menu, as a right click does.
        if event.modifierFlags.contains(.control) {
            viewer.selection = card?.id
            return event
        }
        if isSpaceDown || isMiddle {
            beginPan(at: point)
            return nil
        }
        if let card {
            viewer.selection = card.id
            if event.clickCount == 2, case .file = card.content {
                viewer.open(card)
                return nil
            }
            // Links, buttons and scroll bars inside the card still get the click.
            return event
        }
        if let labeled = viewer.label(atViewPoint: point) {
            viewer.selection = labeled.id
            // A link card's label opens its page in the browser, as in Obsidian, rather than loading it in the card.
            if event.modifierFlags.contains(.command) || (event.clickCount == 2 && labeled.isLink) {
                viewer.open(labeled)
            } else if event.clickCount == 2 {
                viewer.activate(labeled)
            }
            return nil
        }
        viewer.selection = nil
        beginPan(at: point)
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

    /// On the board and not on its floating controls.
    private func isOnBoard(_ point: CGPoint) -> Bool {
        bounds.contains(point) && !(viewer?.controlsFrame.contains(point) ?? false)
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
