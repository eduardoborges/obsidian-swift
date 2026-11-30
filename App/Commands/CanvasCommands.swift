import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the detail area shows a canvas.
    @Entry var canvasViewer: CanvasViewer?
}

/// View › Zoom In, Zoom Out, Reset Zoom, Zoom to Fit and Zoom to Selection, for the canvas on screen.
///
/// The shortcuts exist only while a canvas shows, so they never take a key from another view. Zoom to Fit (⇧1)
/// and Zoom to Selection (⇧2) have no menu shortcut: a menu matches Shift and a digit by the character typed,
/// which on some layouts is a plain digit, and would take it from text fields. The board handles those keys
/// by their position instead.
struct CanvasCommands: Commands {
    @FocusedValue(\.canvasViewer) private var viewer

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                Button("Zoom In") { viewer?.zoomIn() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("+"))
                    .disabled(viewer == nil)
                Button("Zoom Out") { viewer?.zoomOut() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("-"))
                    .disabled(viewer == nil)
                Button("Reset Zoom") { viewer?.resetZoom() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("0"))
                    .disabled(viewer == nil)
                Button("Zoom to Fit") { viewer?.zoomToFit() }
                    .disabled(viewer == nil)
                Button("Zoom to Selection") { viewer?.zoomToSelection() }
                    .disabled(viewer?.selection == nil)
            }
        }
    }
}
