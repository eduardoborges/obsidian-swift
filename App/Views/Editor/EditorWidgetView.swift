import AppKit

/// Holds an editor widget's content over the text. A click selects the widget, which shows a focus ring, and a
/// double-click opens its file. While it's selected, Return puts the caret in its text, which shows it, the arrow
/// keys go to the text or the block before or after it, Esc goes back to the text, typing goes on a line of its
/// own under a block, and Delete takes it out of the note.
final class EditorWidgetView: NSView {
    let content: any EditorWidgetContent
    private weak var host: EditorWidgetHost?
    private let widgetID: Int
    private var menuItems: [WidgetMenuItem] = []
    private var help = ""
    private var isImage = false

    init(content: any EditorWidgetContent, host: EditorWidgetHost, widgetID: Int) {
        self.content = content
        self.host = host
        self.widgetID = widgetID
        super.init(frame: .zero)
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        focusRingType = .exterior
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(label: String, help: String, isImage: Bool, menu: [WidgetMenuItem]) {
        menuItems = menu
        self.help = help
        self.isImage = isImage
        setAccessibilityElement(true)
        setAccessibilityLabel(label)
        contentStateDidChange()
    }

    /// An image that fails to load turns into a chip that opens the file elsewhere, and its help says so. A widget
    /// with controls inside is a group, because VoiceOver reads a button as one element and can't reach them.
    func contentStateDidChange() {
        let failure = content.failure
        toolTip = failure ?? help
        setAccessibilityHelp(failure ?? help)
        setAccessibilityRole(content.handlesClicks ? .group : isImage && failure == nil ? .image : .button)
    }

    override var isFlipped: Bool { true }

    // MARK: Selection

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        host?.selectionDidChange(to: widgetID)
        return true
    }

    override func resignFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        host?.selectionDidChange(to: nil)
        return true
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius: CGFloat = bounds.width > 96 ? 8 : 3
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        noteFocusRingMaskChanged()
    }

    /// Clicks on the content go to the widget, unless the content handles them or they land on a control in it. A
    /// right-click gets the widget's menu, which a card's own menu would hide, except in text being typed, as in a
    /// table's cell, which keeps its own menu with Cut, Copy and Paste.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if Self.isContextClick(NSApp.currentEvent) { return hit is NSText ? hit : self }
        if content.handlesClicks || hit is NSControl { return hit }
        return self
    }

    private static func isContextClick(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        return event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            host?.open(widgetID)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        if let menu = content.contextMenu(at: content.convert(event.locationInWindow, from: nil)) {
            return menu
        }
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        for item in menuItems {
            let menuItem = NSMenuItem(title: item.title, action: #selector(runMenuItem(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = item.title
            menu.addItem(menuItem)
        }
        return menu
    }

    @objc private func runMenuItem(_ sender: NSMenuItem) {
        guard let item = menuItems.first(where: { $0.title == sender.representedObject as? String }) else { return }
        if let action = item.action {
            action()
        } else {
            host?.editSource(of: widgetID)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        if !content.activate() {
            host?.open(widgetID)
        }
        return true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func insertNewline(_ sender: Any?) {
        host?.editSource(of: widgetID)
    }

    override func moveLeft(_ sender: Any?) {
        host?.leave(widgetID, forward: false)
    }

    override func moveUp(_ sender: Any?) {
        host?.leave(widgetID, forward: false)
    }

    override func moveRight(_ sender: Any?) {
        host?.leave(widgetID, forward: true)
    }

    override func moveDown(_ sender: Any?) {
        host?.leave(widgetID, forward: true)
    }

    override func cancelOperation(_ sender: Any?) {
        host?.deselect(widgetID)
    }

    override func deleteBackward(_ sender: Any?) {
        host?.delete(widgetID)
    }

    override func deleteForward(_ sender: Any?) {
        host?.delete(widgetID)
    }

    /// Typing goes on in the text, right after the widget, or on a new line under a block.
    override func insertText(_ insertString: Any) {
        host?.insert(from: widgetID) { textView in
            textView.insertText(insertString, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    // MARK: Edit menu

    // Without these, the text view under the widget would cut, copy, paste or delete its own selection, which can be
    // anywhere in the note.

    @objc func copy(_ sender: Any?) {
        host?.copy(widgetID)
    }

    @objc func cut(_ sender: Any?) {
        host?.copy(widgetID)
        host?.delete(widgetID, actionName: "Cut")
    }

    /// Pastes where typing would go: after the widget, or on a new line under a block.
    @objc func paste(_ sender: Any?) {
        host?.insert(from: widgetID) { $0.paste(sender) }
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        host?.insert(from: widgetID) { $0.pasteAsPlainText(sender) }
    }

    @objc func delete(_ sender: Any?) {
        host?.delete(widgetID)
    }

    override func selectAll(_ sender: Any?) {
        host?.selectAll(from: widgetID)
    }

    override func doCommand(by selector: Selector) {
        // Page Up, Page Down, Home and End scroll the note, which leaves the text's selection alone.
        let scrolls = NSStringFromSelector(selector).hasPrefix("scroll")
        if responds(to: selector) {
            super.doCommand(by: selector)
        } else if !(scrolls && nextResponder?.tryToPerform(selector, with: nil) == true) {
            NSSound.beep()
        }
    }
}

extension EditorWidgetView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(paste(_:)), #selector(pasteAsPlainText(_:)): host?.canPaste(menuItem) ?? false
        default: true
        }
    }
}
