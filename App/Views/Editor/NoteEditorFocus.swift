import AppKit
import Observation

/// The note editor that has the keyboard, including a canvas text card's. The Edit menu's line commands go to it, and
/// ⌘D duplicates lines while it has the keyboard and canvas cards otherwise (see `BlockCommands`).
@MainActor @Observable
final class NoteEditorFocus {
    static let shared = NoteEditorFocus()

    private(set) var hasKeyboard = false
    @ObservationIgnored private(set) weak var editor: MarkdownTextView?

    func editorTookKeyboard(_ editor: MarkdownTextView) {
        self.editor = editor
        if !hasKeyboard {
            hasKeyboard = true
        }
    }

    func editorLostKeyboard(_ editor: MarkdownTextView) {
        guard self.editor === editor || self.editor == nil else { return }
        self.editor = nil
        if hasKeyboard {
            hasKeyboard = false
        }
    }
}
