import SwiftUI

extension FocusedValues {
    /// Set while a PDF shows in its own pane, or while a PDF embedded in a note has the keyboard.
    @Entry var pdfViewer: PDFViewerModel?
}

/// The PDF menu, for the PDF in its own pane or the embedded one that has the keyboard. The shortcuts exist only
/// while there's a PDF to act on, so ⌘F and ⌘G never take a key from the editor, and Zoom In and Zoom Out leave
/// ⌘+ and ⌘- to a canvas on screen.
struct PDFCommands: Commands {
    @FocusedValue(\.pdfViewer) private var pdf
    @FocusedValue(\.canvasViewer) private var canvas

    var body: some Commands {
        CommandMenu("PDF") {
            Button("Find…") { pdf?.showFind() }
                .keyboardShortcut(shortcut("f"))
                .disabled(!isLoaded)
            Button("Find Next") { pdf?.showMatch(forward: true) }
                .keyboardShortcut(shortcut("g"))
                .disabled(pdf?.matches.isEmpty ?? true)
            Button("Find Previous") { pdf?.showMatch(forward: false) }
                .keyboardShortcut(shortcut("g", modifiers: [.command, .shift]))
                .disabled(pdf?.matches.isEmpty ?? true)

            Divider()

            Button("Go to Page…") { pdf?.focusPageField() }
                .keyboardShortcut(shortcut("g", modifiers: [.command, .option]))
                .disabled(!isLoaded)
            Button("Previous Page") { pdf?.goToPreviousPage() }
                .disabled(!(pdf?.canGoToPreviousPage ?? false))
            Button("Next Page") { pdf?.goToNextPage() }
                .disabled(!(pdf?.canGoToNextPage ?? false))

            Divider()

            Button("Zoom In") { pdf?.zoomIn() }
                .keyboardShortcut(canvas == nil ? shortcut("+") : nil)
                .disabled(!isLoaded || !(pdf?.canZoomIn ?? false))
            Button("Zoom Out") { pdf?.zoomOut() }
                .keyboardShortcut(canvas == nil ? shortcut("-") : nil)
                .disabled(!isLoaded || !(pdf?.canZoomOut ?? false))
            Button("Fit Width") { pdf?.fitWidth() }
                .disabled(!isLoaded)
            Button("Fit Height") { pdf?.fitHeight() }
                .disabled(!isLoaded)
            Picker("Page Layout", selection: Binding(get: { pdf?.layout ?? .single }, set: { pdf?.layout = $0 })) {
                ForEach(PDFPageLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .disabled(!isLoaded)

            Divider()

            // Preview's shortcuts for its sidebar.
            Toggle("Hide Sidebar", isOn: sidebar(nil))
                .keyboardShortcut(shortcut("1", modifiers: [.command, .option]))
                .disabled(!isLoaded)
            Toggle("Thumbnails", isOn: sidebar(.thumbnails))
                .keyboardShortcut(shortcut("2", modifiers: [.command, .option]))
                .disabled(!isLoaded)
            Toggle("Outline", isOn: sidebar(.outline))
                .keyboardShortcut(shortcut("3", modifiers: [.command, .option]))
                .disabled(!isLoaded)
            Toggle("Adapt to Theme", isOn: Binding(get: { pdf?.adaptsToTheme ?? false }, set: { pdf?.adaptsToTheme = $0 }))
                .disabled(pdf == nil)

            Divider()

            Button("Copy Link to Page") { pdf?.copyLinkToPage() }
                .disabled(!isLoaded)
        }
    }

    private var isLoaded: Bool {
        pdf?.state == .loaded
    }

    private func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        pdf == nil ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    /// On while the sidebar shows `content`, or while it's hidden for `nil`.
    private func sidebar(_ content: PDFSidebarContent?) -> Binding<Bool> {
        Binding {
            guard let pdf else { return false }
            guard let content else { return !pdf.showsSidebar }
            return pdf.showsSidebar && pdf.sidebarContent == content
        } set: { isOn in
            guard let pdf, isOn else { return }
            if let content {
                pdf.sidebarContent = content
                pdf.showsSidebar = true
            } else {
                pdf.showsSidebar = false
            }
        }
    }
}
