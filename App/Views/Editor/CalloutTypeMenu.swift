import AppKit
import VaultKit

extension MarkdownTextView {
    /// Format › Callout Type, and the Callout Type menu on a callout's first line: makes the callout at the caret, or
    /// at the location the menu item carries, one of the type its tag picks out of `CalloutType.menu`.
    @objc func setCalloutType(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, CalloutType.menu.indices.contains(item.tag) else { return }
        let text = string
        let location = item.representedObject as? Int ?? selectedRange().location
        guard let callout = CalloutType.callout(at: location, in: LivePreview.analyze(text).blocks, text: text as NSString) else {
            NSSound.beep()
            return
        }
        guard let edit = CalloutType.edit(setting: CalloutType.menu[item.tag], of: callout, in: text as NSString) else { return }
        _ = applyEdits([edit], to: text, actionName: "Change Callout Type")
    }
}

enum CalloutTypeMenu {
    /// The Callout Type submenu for a context menu opened at `location` on the first line of a callout, with its
    /// type checked. Nil anywhere else.
    @MainActor
    static func item(at location: Int, blocks: [LivePreview.Block], in text: NSString, for textView: MarkdownTextView) -> NSMenuItem? {
        guard let callout = CalloutType.callout(at: location, in: blocks, text: text), case .callout(let kind, _) = callout.kind else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        guard NSLocationInRange(callout.range.location, line) else { return nil }
        let menu = NSMenu(title: "Callout Type")
        for (index, type) in CalloutType.menu.enumerated() {
            let item = NSMenuItem(title: type.capitalized, action: #selector(MarkdownTextView.setCalloutType(_:)), keyEquivalent: "")
            item.tag = index
            item.target = textView
            item.representedObject = location
            item.state = type == kind ? .on : .off
            menu.addItem(item)
        }
        let item = NSMenuItem(title: "Callout Type", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
