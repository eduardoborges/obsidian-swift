import AppKit
import PDFKit
import SwiftUI

extension View {
    /// On a note, ⌘= does what View › Zoom In (⌘+) does, as in Safari: ⌘+ takes Shift on most layouts, and a
    /// menu item holds only one shortcut. A canvas handles the key itself.
    func fontSizeKeys(_ vault: VaultModel) -> some View {
        modifier(FontSizeKeys(vault: vault))
    }
}

private struct FontSizeKeys: ViewModifier {
    let vault: VaultModel
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    handle(event) ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the key changed the font size. Otherwise it goes on as usual.
    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == .command, event.charactersIgnoringModifiers == "=", vault.openNote != nil,
              vault.openCanvas == nil, !vault.isShowingQuickOpen, !Self.isInPDF(event.window?.firstResponder) else { return false }
        vault.increaseFontSize()
        return true
    }

    /// While a PDF embedded in the note has the keyboard, the menu's Zoom In zooms the PDF, so ⌘= is left to it as
    /// well.
    private static func isInPDF(_ responder: NSResponder?) -> Bool {
        var view = responder as? NSView
        while let current = view {
            if current is PDFView { return true }
            view = current.superview
        }
        return false
    }
}
