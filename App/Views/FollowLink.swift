import AppKit

extension LiveTextView {
    /// Go › Follow Link: opens the link the caret is on, or just after, the way a click on it does. Beeps when
    /// the caret isn't on a link.
    @objc func followLinkAtCaret(_ sender: Any?) {
        let caret = selectedRange().location
        let length = (string as NSString).length
        for location in [caret, caret - 1] where (0..<length).contains(location) {
            if let link = textStorage?.attribute(.link, at: location, effectiveRange: nil) {
                clicked(onLink: link, at: location)
                return
            }
        }
        NSSound.beep()
    }
}
