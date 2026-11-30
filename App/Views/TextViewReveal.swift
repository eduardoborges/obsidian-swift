import AppKit

extension NSTextView {
    /// Selects `range`, scrolls to it and points at it with the indicator Find uses, unless it's only a caret.
    /// A text view for a note that has just opened has no window or width yet, so this waits a moment for them.
    func reveal(_ range: NSRange, attemptsLeft: Int = 10) {
        guard window != nil, bounds.width > 0 else {
            guard attemptsLeft > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                reveal(range, attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        // The note can be shorter than when the range was found.
        let length = (string as NSString).length
        let location = min(range.location, length)
        let range = NSRange(location: location, length: min(range.length, length - location))
        window?.makeFirstResponder(self)
        setSelectedRange(range)
        scrollRangeToVisible(range)
        if range.length > 0 {
            showFindIndicator(for: range)
        }
    }

    /// Takes the keyboard, leaving the caret where it is. Like `reveal`, this waits a moment for a window.
    func takeFocus(attemptsLeft: Int = 10) {
        guard let window else {
            guard attemptsLeft > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                takeFocus(attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        window.makeFirstResponder(self)
    }
}
