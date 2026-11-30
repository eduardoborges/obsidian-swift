import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the detail area shows a canvas.
    @Entry var canvasViewer: CanvasViewer?
}

/// File › Canvas Card, with the selected card's context menu, File › Export Canvas as Image, View › Zoom In, Zoom Out, Reset Zoom, Zoom to
/// Fit, Zoom to Selection and Show Canvas Problems, and the Canvas menu, which adds cards, edits the selection,
/// jumps to a group and holds Read-Only and snapping, for the canvas on screen. Zoom In and Zoom Out work on a PDF
/// too, when no canvas shows.
///
/// The shortcuts exist only while a canvas shows, so they never take a key from another view. Zoom to Fit (⇧1)
/// and Zoom to Selection (⇧2) have no menu shortcut: a menu matches Shift and a digit by the character typed,
/// which on some layouts is a plain digit, and would take it from text fields. The board handles those keys
/// by their position instead.
struct CanvasCommands: Commands {
    @FocusedValue(\.canvasViewer) private var viewer
    @FocusedValue(\.pdfViewer) private var pdf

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
        CommandGroup(after: .importExport) {
            Button("Export Canvas as Image…") { viewer?.sheet = .exportImage }
                .disabled(!(viewer?.canExportImage ?? false))
        }
        CommandGroup(after: .toolbar) {
            Section {
                Button("Zoom In") {
                    if let viewer { viewer.zoomIn() } else { pdf?.zoomIn() }
                }
                .keyboardShortcut(viewer == nil && pdf == nil ? nil : KeyboardShortcut("+"))
                .disabled(!(viewer?.canZoomIn ?? pdfCanZoom(in: true)))
                Button("Zoom Out") {
                    if let viewer { viewer.zoomOut() } else { pdf?.zoomOut() }
                }
                .keyboardShortcut(viewer == nil && pdf == nil ? nil : KeyboardShortcut("-"))
                .disabled(!(viewer?.canZoomOut ?? pdfCanZoom(in: false)))
                Button("Reset Zoom") { viewer?.resetZoom() }
                    .keyboardShortcut(viewer == nil ? nil : KeyboardShortcut("0"))
                    .disabled(viewer == nil)
                Button("Zoom to Fit") { viewer?.zoomToFit() }
                    .disabled(viewer == nil)
                Button("Zoom to Selection") { viewer?.zoomToSelection() }
                    .disabled(!(viewer?.hasSelection ?? false))
                Button("Show Canvas Problems") { viewer?.showsProblems = true }
                    .disabled(viewer?.scene?.canvas.problems.isEmpty ?? true)
            }
        }
        CommandMenu("Canvas") {
            if let viewer {
                CanvasMenuBarItems(viewer: viewer)
            } else {
                Text("Open a canvas to edit it")
            }
        }
    }

    private func pdfCanZoom(in zoomsIn: Bool) -> Bool {
        guard let pdf, pdf.state == .loaded else { return false }
        return zoomsIn ? pdf.canZoomIn : pdf.canZoomOut
    }
}

/// The Canvas menu's items for the canvas on screen.
private struct CanvasMenuBarItems: View {
    @Bindable var viewer: CanvasViewer

    var body: some View {
        CanvasAddMenu(viewer: viewer)
        Divider()
        CanvasEditMenu(viewer: viewer, inMenuBar: true)
        Divider()
        Menu("Jump to Group") {
            ForEach(viewer.groups) { group in
                Button(group.labelText.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled Group") { viewer.zoomToGroup(group) }
            }
        }
        .disabled(viewer.groups.isEmpty)
        Divider()
        CanvasSettingsToggles(viewer: viewer)
    }
}
