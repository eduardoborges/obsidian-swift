import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the detail area shows a canvas.
    @Entry var canvasViewer: CanvasViewer?
}

/// File › Canvas Card, with the selected card's context menu, and View › Zoom In, Zoom Out, Reset Zoom, Zoom to
/// Fit, Zoom to Selection and Show Canvas Problems, for the canvas on screen.
///
/// The shortcuts exist only while a canvas shows, so they never take a key from another view. Zoom to Fit (⇧1)
/// and Zoom to Selection (⇧2) have no menu shortcut: a menu matches Shift and a digit by the character typed,
/// which on some layouts is a plain digit, and would take it from text fields. The board handles those keys
/// by their position instead.
struct CanvasCommands: Commands {
    @FocusedValue(\.canvasViewer) private var viewer

    var body: some Commands {
        CommandGroup(after: .newItem) {
            let node = viewer?.selectedNode
            Menu(node?.isGroup == true ? "Canvas Group" : "Canvas Card") {
                if let viewer, let node {
                    CanvasCardMenu(node: node, isLive: viewer.liveLinks.contains(node.id), viewer: viewer)
                }
            }
            .disabled(node == nil)
        }
        CommandGroup(after: .toolbar) {
            Section {
                Button("Zoom In") { viewer?.zoomIn() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("+"))
                    .disabled(!(viewer?.canZoomIn ?? false))
                Button("Zoom Out") { viewer?.zoomOut() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("-"))
                    .disabled(!(viewer?.canZoomOut ?? false))
                Button("Reset Zoom") { viewer?.resetZoom() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("0"))
                    .disabled(viewer == nil)
                Button("Zoom to Fit") { viewer?.zoomToFit() }
                    .disabled(viewer == nil)
                Button("Zoom to Selection") { viewer?.zoomToSelection() }
                    .disabled(viewer?.selection == nil)
                Button("Show Canvas Problems") { viewer?.showsProblems = true }
                    .disabled(viewer?.scene?.canvas.problems.isEmpty ?? true)
            }
        }
    }
}
