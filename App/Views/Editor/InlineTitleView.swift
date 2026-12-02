import AppKit
import SwiftUI

/// Obsidian's inline title, as NoteView hands it to the editors and reading view: the note's name above its text,
/// where typing a new name renames the note.
struct InlineTitle {
    /// The note's name, without `.md`.
    var name: String
    /// Why a typed name can't be used, if it can't.
    var problem: (String) -> String?
    var rename: (String) -> Void
    /// Take the keyboard with the name selected, as a new note does.
    var takesFocus = false
    /// Runs once the title has the keyboard, so `takesFocus` can be cleared.
    var onFocus: () -> Void = {}
    /// File › Rename asked for the keyboard. The title takes it while the note shows its top, as in Obsidian, or
    /// while its name is already being edited.
    var isRenameRequested = false
    /// Runs once the title has answered File › Rename, with whether it took the keyboard.
    var onRenameRequest: (_ tookKeyboard: Bool) -> Void = { _ in }
}

/// The inline title's field, with the reason a typed name can't be used under it. Return or leaving the field
/// renames the note. On Return, a name that can't be used stays for fixing; leaving the field brings back the
/// note's name.
final class InlineTitleView: NSView, NSTextFieldDelegate {
    /// Gives the keyboard to the note's text, at the start of its body.
    var onLeave: () -> Void = {}
    /// Runs when the height changes, as the reason shows or hides or the name wraps differently.
    var onResize: () -> Void = {}

    private(set) var title: InlineTitle
    let field = NSTextField()
    private let problemLabel = NSTextField(wrappingLabelWithString: "")
    /// The title when editing began. Leaving the field renames that note.
    private var editing: InlineTitle?
    private var typography: Typography

    /// Shown under the name while it can't be used.
    var problem: String? {
        problemLabel.isHidden ? nil : problemLabel.stringValue
    }

    init(title: InlineTitle, typography: Typography) {
        self.title = title
        self.typography = typography
        super.init(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isEditable = true
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.textColor = .labelColor
        field.stringValue = title.name
        field.delegate = self
        field.setAccessibilityLabel("Title")
        problemLabel.textColor = .secondaryLabelColor
        problemLabel.isHidden = true
        addSubview(field)
        addSubview(problemLabel)
        applyFonts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func update(_ title: InlineTitle, typography: Typography) {
        self.title = title
        if typography != self.typography {
            self.typography = typography
            applyFonts()
            onResize()
        }
        if editing == nil, field.stringValue != title.name {
            field.stringValue = title.name
            onResize()
        }
        if title.takesFocus {
            Task { [onFocus = title.onFocus] in
                focus()
                onFocus()
            }
        }
        if title.isRenameRequested {
            Task { [onRenameRequest = title.onRenameRequest] in
                let takes = hasKeyboard || isScrolledToTop
                if takes { focus() }
                onRenameRequest(takes)
            }
        }
    }

    /// Whether the note shows its very top. Obsidian's Rename file checks this before it uses the title.
    var isScrolledToTop: Bool {
        guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return true }
        // The editors' text view doesn't start at the clip view's zero.
        let top = document.frame.minY - scrollView.contentInsets.top
        return scrollView.contentView.bounds.minY - top < 0.5
    }

    /// Takes the keyboard with the whole name selected. Waits a moment for a window, as a new note's view has none
    /// yet.
    func focus(attemptsLeft: Int = 10) {
        // Making the field first responder again would end the edit, which renames the note or drops what was typed.
        if let editor = field.currentEditor() {
            editor.selectAll(nil)
            scrollToVisible(bounds)
            return
        }
        guard let window else {
            guard attemptsLeft > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                focus(attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    var hasKeyboard: Bool {
        field.currentEditor() != nil
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        var height = measure(field, text: field.stringValue, width: width)
        if !problemLabel.isHidden {
            height += 4 + measure(problemLabel, text: problemLabel.stringValue, width: width)
        }
        return height
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let fieldHeight = measure(field, text: field.stringValue, width: width)
        field.frame = NSRect(x: 0, y: 0, width: width, height: fieldHeight)
        problemLabel.frame = NSRect(x: 0, y: fieldHeight + 4, width: width, height: measure(problemLabel, text: problemLabel.stringValue, width: width))
    }

    private func applyFonts() {
        field.font = .systemFont(ofSize: typography.headingSize(level: 1), weight: .bold)
        problemLabel.font = .systemFont(ofSize: typography.scaled(12))
    }

    /// The height `text` takes in `control` at `width`. A copy of its cell, since the field's own holds the text
    /// from before editing began.
    private func measure(_ control: NSControl, text: String, width: CGFloat) -> CGFloat {
        guard let cell = control.cell?.copy() as? NSCell else { return 0 }
        // An empty name still takes a line.
        cell.stringValue = text.isEmpty ? " " : text
        return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height)
    }

    private func show(problem: String?) {
        let hidden = problem == nil
        guard problemLabel.isHidden != hidden || problemLabel.stringValue != (problem ?? "") else { return }
        problemLabel.stringValue = problem ?? ""
        problemLabel.isHidden = hidden
        needsLayout = true
        onResize()
    }

    /// Why `typed` can't be the note's name. Nil for the name it already has.
    private func problem(for typed: String) -> String? {
        let title = editing ?? title
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name == title.name ? nil : title.problem(name)
    }

    private func isOnLastLine(_ textView: NSTextView) -> Bool {
        let length = (textView.string as NSString).length
        let singleLine = measure(field, text: " ", width: field.bounds.width)
        return NSMaxRange(textView.selectedRange()) == length || field.bounds.height <= singleLine
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidBeginEditing(_ notification: Notification) {
        editing = title
    }

    func controlTextDidChange(_ notification: Notification) {
        show(problem: problem(for: field.stringValue))
        needsLayout = true
        onResize()
    }

    /// The one place a rename happens, however the editing ended: Return, Tab, a click elsewhere or Escape.
    func controlTextDidEndEditing(_ notification: Notification) {
        let title = editing ?? title
        editing = nil
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != title.name, title.problem(name) == nil {
            field.stringValue = name
            title.rename(name)
        } else {
            field.stringValue = self.title.name
        }
        show(problem: nil)
        needsLayout = true
        onResize()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            // The reason is already showing under the name.
            guard problem(for: textView.string) == nil else {
                NSSound.beep()
                return true
            }
            onLeave()
        case #selector(NSResponder.cancelOperation(_:)):
            textView.string = (editing ?? title).name
            onLeave()
        case #selector(NSResponder.insertTab(_:)):
            onLeave()
        case #selector(NSResponder.moveDown(_:)) where isOnLastLine(textView):
            onLeave()
        default:
            return false
        }
        return true
    }
}

/// The inline title in reading view.
struct InlineTitleField: NSViewRepresentable {
    let title: InlineTitle
    let onLeave: () -> Void
    @Environment(\.typography) private var typography

    func makeNSView(context: Context) -> InlineTitleView {
        InlineTitleView(title: title, typography: typography)
    }

    func updateNSView(_ view: InlineTitleView, context: Context) {
        // SwiftUI's focus doesn't take the keyboard from an AppKit field, so the field lets go first.
        view.onLeave = { [weak view, onLeave] in
            view?.window?.makeFirstResponder(nil)
            onLeave()
        }
        view.onResize = { [weak view] in view?.invalidateIntrinsicContentSize() }
        view.update(title, typography: typography)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InlineTitleView, context: Context) -> CGSize? {
        let width = proposal.width ?? Typography.readableWidth
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}
