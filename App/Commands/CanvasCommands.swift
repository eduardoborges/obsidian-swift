import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the detail area shows a canvas.
    @Entry var canvasViewer: CanvasViewer?
}

/// File › Canvas Card, with the selected card's context menu, File › Export Canvas as Image, View › Zoom In, Zoom Out, Reset Zoom, Zoom to
/// Fit, Zoom to Selection and Show Canvas Problems, and the Canvas menu, which adds cards, edits the selection,
/// jumps to a group and holds Read-Only and snapping, for the canvas on screen. Zoom In and Zoom Out work on a PDF
/// when no canvas shows. With neither, and a note open, Zoom In, Zoom Out and Reset Zoom zoom the note's text, the
/// part of Obsidian's window zoom the app has, and leave the font size alone. View › Increase Font Size and Decrease
/// Font Size change it, like Obsidian's commands of those names, which have no shortcut either.
///
/// Zoom to Fit (⇧1) and Zoom to Selection (⇧2) have no menu shortcut: a menu matches Shift and a digit by the
/// character typed, which on some layouts is a plain digit, and would take it from text fields. The board handles
/// those keys by their position instead.
struct CanvasCommands: Commands {
    let vault: VaultModel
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
                    if let viewer { viewer.zoomIn() } else if let pdf { pdf.zoomIn() } else { vault.zoomIn() }
                }
                .keyboardShortcut("+")
                .disabled(!canZoom(in: true))
                Button("Zoom Out") {
                    if let viewer { viewer.zoomOut() } else if let pdf { pdf.zoomOut() } else { vault.zoomOut() }
                }
                .keyboardShortcut("-")
                .disabled(!canZoom(in: false))
                Button("Reset Zoom") {
                    if let viewer { viewer.resetZoom() } else { vault.resetZoom() }
                }
                .keyboardShortcut("0")
                // A PDF has no zoom to go back to.
                .disabled(viewer == nil && !(zoomsNote && vault.canResetZoom))
                Button("Zoom to Fit") { viewer?.zoomToFit() }
                    .disabled(viewer == nil)
                Button("Zoom to Selection") { viewer?.zoomToSelection() }
                    .disabled(!(viewer?.hasSelection ?? false))
                Button("Show Canvas Problems") { viewer?.showsProblems = true }
                    .disabled(viewer?.scene?.canvas.problems.isEmpty ?? true)
            }
            Section {
                Button("Increase Font Size") { vault.increaseFontSize() }
                    .disabled(!vault.canIncreaseFontSize)
                Button("Decrease Font Size") { vault.decreaseFontSize() }
                    .disabled(!vault.canDecreaseFontSize)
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

    private func canZoom(in zoomsIn: Bool) -> Bool {
        if let viewer {
            return zoomsIn ? viewer.canZoomIn : viewer.canZoomOut
        }
        if let pdf {
            return pdf.state == .loaded && (zoomsIn ? pdf.canZoomIn : pdf.canZoomOut)
        }
        return zoomsNote && (zoomsIn ? vault.canZoomIn : vault.canZoomOut)
    }

    /// True when a note is open and there's no canvas or PDF to zoom, so Zoom In, Zoom Out and Reset Zoom zoom the
    /// note.
    private var zoomsNote: Bool {
        viewer == nil && pdf == nil && vault.openNote != nil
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
