import AppKit
import SwiftUI
import VaultKit

/// The context menu of the selected cards and groups: what the one selected card can do, then the editing
/// commands for the selection.
struct CanvasSelectionMenu: View {
    let viewer: CanvasViewer

    var body: some View {
        if let node = viewer.selectedNode {
            CanvasCardMenu(node: node, isLive: viewer.liveLinks.contains(node.id), viewer: viewer)
            Divider()
        }
        CanvasEditMenu(viewer: viewer)
    }
}

/// The context menu of a connection. `clickPoint`, in canvas units, decides which end Follow Connection goes to.
struct CanvasEdgeMenu: View {
    let viewer: CanvasViewer
    let edge: CanvasEdge
    var clickPoint: CGPoint?

    var body: some View {
        CanvasEditMenu(viewer: viewer, clickPoint: clickPoint)
    }
}

/// The context menu of the empty canvas: what to add at the click.
struct CanvasBoardMenu: View {
    let viewer: CanvasViewer
    /// Where the menu was opened, in canvas units.
    let point: CGPoint

    var body: some View {
        CanvasAddMenu(viewer: viewer, point: point)
        Divider()
        Button("Select All") { viewer.selectAll() }
            .disabled(viewer.scene?.nodes.isEmpty ?? true)
        Divider()
        Button("Zoom to Fit") { viewer.zoomToFit() }
        Button("Reset Zoom") { viewer.resetZoom() }
        Divider()
        Button("Export as Image…") { viewer.sheet = .exportImage }
            .disabled(!viewer.canExportImage)
    }
}

/// Add Text Card, a note or media file from the vault, a web page or a group, at `point` or the middle of the view.
struct CanvasAddMenu: View {
    let viewer: CanvasViewer
    var point: CGPoint?

    var body: some View {
        Group {
            Button("Add Text Card") { viewer.addTextCard(at: point) }
            Button("Add Note from Vault…") { viewer.sheet = .addFiles(.notes, at: point ?? viewer.viewCenter) }
            Button("Add Media from Vault…") { viewer.sheet = .addFiles(.media, at: point ?? viewer.viewCenter) }
            Button("Add Web Page…") { viewer.sheet = .webPage(at: point ?? viewer.viewCenter) }
            Button("Add Group") { viewer.addGroup(at: point) }
        }
        .disabled(!viewer.isEditable)
    }
}

/// The editing commands for what's selected, in the context menus and the Canvas menu.
struct CanvasEditMenu: View {
    let viewer: CanvasViewer
    var clickPoint: CGPoint?
    /// The menu bar keeps the commands for any selection in place, turned off while nothing they act on is
    /// selected, and shows the shortcuts that work there. A context menu lists only what applies.
    var inMenuBar = false

    var body: some View {
        let node = viewer.selectedNode
        let edge = viewer.selectedEdge
        let nodeCount = viewer.selectedNodes.count
        let isEditable = viewer.isEditable
        // Off while a card's text is being edited, so the shortcuts don't act on the card being typed in. A
        // command that can't act gives up its shortcut, since a menu item that's off still takes the key.
        let canGroup = isEditable && nodeCount > 0 && viewer.editing == nil
        // Moving the view works on a read-only canvas too.
        if inMenuBar || edge != nil {
            Button("Follow Connection") { if let edge { viewer.followConnection(edge, near: clickPoint) } }
                .disabled(edge == nil)
        }
        if inMenuBar || node != nil {
            CanvasConnectionsMenu(viewer: viewer, node: node)
        }
        if let node {
            nodeItems(node)
                .disabled(!isEditable)
        }
        if inMenuBar || node != nil {
            Button("Connect To…") { if let node { viewer.sheet = .connect(from: node.id) } }
                .disabled(!isEditable || node == nil)
        }
        if inMenuBar || edge != nil {
            Button("Edit Label") { if let edge { viewer.beginEditing(.edgeLabel(edge.id)) } }
                .disabled(!isEditable || edge == nil)
        }
        if inMenuBar || !viewer.selectedEdges.isEmpty {
            CanvasDirectionMenu(viewer: viewer, isEnabled: isEditable && !viewer.selectedEdges.isEmpty)
        }
        if inMenuBar || viewer.hasSelection {
            CanvasColorMenu(viewer: viewer, isEnabled: isEditable && viewer.hasSelection)
        }
        if inMenuBar || nodeCount > 0 {
            Divider()
            // ⌘G is Find Next everywhere on the Mac, and the PDF menu's Go to Page takes ⌥⌘G.
            Button("Group Cards") { viewer.groupSelection() }
                .keyboardShortcut(inMenuBar && canGroup ? KeyboardShortcut("g", modifiers: [.command, .control]) : nil)
                .disabled(!canGroup)
            // While a note editor beside the canvas has the keyboard, ⌘D belongs to its Duplicate Line.
            Button("Duplicate") { viewer.duplicateSelection() }
                .keyboardShortcut(inMenuBar && canGroup && !NoteEditorFocus.shared.hasKeyboard ? KeyboardShortcut("d") : nil)
                .disabled(!canGroup)
            CanvasSizeMenu(viewer: viewer, isEnabled: isEditable && nodeCount > 0)
        }
        if inMenuBar || nodeCount > 1 {
            CanvasLayoutMenus(viewer: viewer, isEnabled: isEditable)
        }
        if inMenuBar || viewer.hasSelection {
            Divider()
            Button("Remove") { viewer.removeSelection() }
                .disabled(!isEditable || !viewer.hasSelection)
        }
    }

    @ViewBuilder
    private func nodeItems(_ node: CanvasNode) -> some View {
        switch node.content {
        case .text:
            Button("Edit") { viewer.beginEditing(.card(node.id)) }
            Button("Convert to File…") { viewer.sheet = .convertToFile(node: node.id) }
        case .file(let path, let subpath):
            if let file = viewer.file(atPath: path) {
                Button("Swap File…") { viewer.sheet = .swapFile(node: node.id, CanvasFileChoice(file: file)) }
                if file.kind == .note {
                    Button("Narrow to Heading or Block…") { viewer.sheet = .narrow(node: node.id) }
                }
            } else {
                Button("Swap File…") { viewer.sheet = .swapFile(node: node.id, .notes) }
            }
            if subpath != nil {
                Button("Show Whole Note") { viewer.narrow(node.id, to: nil) }
            }
        case .group(_, let background, let style):
            Button("Rename Group") { viewer.beginEditing(.groupLabel(node.id)) }
            Button(background == nil ? "Set Background…" : "Replace Background…") { viewer.sheet = .background(group: node.id) }
            if background != nil {
                Picker("Background Style", selection: Binding(
                    get: { style ?? .cover },
                    set: { viewer.setBackgroundStyle(of: node.id, to: $0) }
                )) {
                    Text("Cover").tag(CanvasBackgroundStyle.cover)
                    Text("Keep Aspect Ratio").tag(CanvasBackgroundStyle.ratio)
                    Text("Repeat").tag(CanvasBackgroundStyle.repeat)
                }
                .pickerStyle(.menu)
                Button("Remove Background") { viewer.setBackground(of: node.id, to: nil) }
            }
        case .link:
            Button("Change URL…") { viewer.sheet = .changeAddress(node: node.id) }
        case .unknown:
            EmptyView()
        }
    }
}

/// A node's connections, each with the node at its other end. Picking one selects it, so the keyboard can reach
/// what a click on the line reaches: its label, direction, color and Follow Connection.
struct CanvasConnectionsMenu: View {
    let viewer: CanvasViewer
    let node: CanvasNode?

    var body: some View {
        let connections = node.map { viewer.connections(of: $0.id) } ?? []
        Menu("Select Connection") {
            if let node, !connections.isEmpty {
                ForEach(connections, id: \.edge.id) { connection in
                    let arrow = connection.edge.from.node == node.id ? "To" : "From"
                    let label = connection.edge.label.map { " (\($0))" } ?? ""
                    Button("\(arrow) \(connection.other.accessibilityTitle)\(label)") { viewer.selectConnection(connection.edge.id) }
                }
            } else {
                Button(node == nil ? "No Card Selected" : "No Connections") {}
                    .disabled(true)
            }
        }
    }
}

/// Size: the selected cards a grid step wider, narrower, taller or shorter. Option and the arrow keys do the
/// same a unit at a time on the board. The menu shows no shortcut for them, since a menu would take Option-arrow
/// from text fields too.
struct CanvasSizeMenu: View {
    let viewer: CanvasViewer
    /// Turns the items off and leaves the submenu open to show them.
    var isEnabled = true

    var body: some View {
        let step = Int(CanvasSnapping.gridSize)
        Menu("Size") {
            Group {
                Button("Wider") { viewer.resizeSelection(width: step, height: 0) }
                Button("Narrower") { viewer.resizeSelection(width: -step, height: 0) }
                Button("Taller") { viewer.resizeSelection(width: 0, height: step) }
                Button("Shorter") { viewer.resizeSelection(width: 0, height: -step) }
            }
            .disabled(!isEnabled)
        }
    }
}

/// Align and Arrange, for two cards or more, and Distribute, for three or more. The submenus open either way,
/// to show what they hold.
struct CanvasLayoutMenus: View {
    let viewer: CanvasViewer
    var isEnabled = true

    var body: some View {
        let count = viewer.selectedNodes.count
        Menu("Align") {
            Group {
                Button("Align Left") { viewer.align(.left) }
                Button("Align Center") { viewer.align(.center) }
                Button("Align Right") { viewer.align(.right) }
                Divider()
                Button("Align Top") { viewer.align(.top) }
                Button("Align Middle") { viewer.align(.middle) }
                Button("Align Bottom") { viewer.align(.bottom) }
            }
            .disabled(!isEnabled || count < 2)
        }
        Menu("Distribute") {
            Group {
                Button("Distribute Horizontal Spacing") { viewer.distribute(.horizontal) }
                Button("Distribute Vertical Spacing") { viewer.distribute(.vertical) }
            }
            .disabled(!isEnabled || count < 3)
        }
        Menu("Arrange") {
            Group {
                Button("Arrange in a Row") { viewer.arrange(.row) }
                Button("Arrange in a Column") { viewer.arrange(.column) }
                Button("Arrange in a Grid") { viewer.arrange(.grid) }
            }
            .disabled(!isEnabled || count < 2)
        }
    }
}

/// Line Direction for the selected connections, with a check by the selected connection's direction.
struct CanvasDirectionMenu: View {
    let viewer: CanvasViewer
    var isEnabled = true

    private static let directions: [(CanvasEdgeDirection, String)] = [
        (.nondirectional, "Nondirectional"), (.unidirectional, "Unidirectional"), (.bidirectional, "Bidirectional"),
    ]

    var body: some View {
        let current = viewer.selectedEdge?.direction
        Menu("Line Direction") {
            ForEach(Self.directions, id: \.0) { direction, name in
                Toggle(name, isOn: Binding(get: { current == direction }, set: { _ in viewer.setDirection(direction) }))
            }
            .disabled(!isEnabled)
        }
    }
}

/// The six preset colors, no color, and any other through the system color panel.
struct CanvasColorMenu: View {
    let viewer: CanvasViewer
    /// Turns the colors off and leaves the submenu open to show them.
    var isEnabled = true

    var body: some View {
        let current = viewer.selectionColor
        Menu("Color") {
            Group {
                Toggle("No Color", isOn: Binding(get: { current == .some(nil) }, set: { _ in viewer.setColor(nil) }))
                Divider()
                ForEach(CanvasColor.Preset.allCases, id: \.self) { preset in
                    Toggle(isOn: Binding(get: { current == .some(.preset(preset)) }, set: { _ in viewer.setColor(.preset(preset)) })) {
                        Label {
                            Text(preset.name)
                        } icon: {
                            Image(nsImage: CanvasColorSwatch.image(CanvasColor.preset(preset).color.map(NSColor.init) ?? .gray))
                        }
                    }
                }
                Divider()
                Button("Custom Color…") { CanvasColorPicker.shared.show(for: viewer) }
            }
            .disabled(!isEnabled)
        }
    }
}

extension CanvasColor.Preset {
    var name: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .cyan: "Cyan"
        case .purple: "Purple"
        }
    }
}

/// A small filled circle for a color in a menu, which keeps its color rather than taking the menu's.
enum CanvasColorSwatch {
    static func image(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Custom Color…: the system color panel, whose changes color the selection. All the changes made while the
/// panel stays on the same selection undo as one step.
final class CanvasColorPicker: NSObject {
    static let shared = CanvasColorPicker()

    private weak var viewer: CanvasViewer?
    private var ids: Set<String> = []
    private var hasRegisteredUndo = false

    func show(for viewer: CanvasViewer) {
        let panel = NSColorPanel.shared
        // The color goes in before the target, so showing the panel doesn't color anything yet.
        panel.setTarget(nil)
        panel.showsAlpha = false
        if case .some(.some(let color)) = viewer.selectionColor, let swiftUIColor = color.color {
            panel.color = NSColor(swiftUIColor)
        }
        self.viewer = viewer
        ids = viewer.selectedNodes.union(viewer.selectedEdges)
        hasRegisteredUndo = false
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ panel: NSColorPanel) {
        // As in `CanvasViewer.edit`, an edit in place still open goes on the undo stack first.
        viewer?.endEditing()
        guard let viewer, viewer.isEditable, var canvas = viewer.document.canvas,
              let rgb = panel.color.usingColorSpace(.sRGB) else { return }
        let selected = viewer.selectedNodes.union(viewer.selectedEdges)
        guard !selected.isEmpty else { return }
        if selected != ids {
            ids = selected
            hasRegisteredUndo = false
        }
        let before = canvas
        // Wide-gamut colors can reach past 0 and 1 in sRGB.
        let byte = { (component: CGFloat) in UInt8((min(max(component, 0), 1) * 255).rounded()) }
        canvas.setColor(.rgb(red: byte(rgb.redComponent), green: byte(rgb.greenComponent), blue: byte(rgb.blueComponent)), of: ids)
        guard canvas != before else { return }
        viewer.document.update(canvas)
        viewer.refreshScene()
        if !hasRegisteredUndo {
            hasRegisteredUndo = true
            viewer.registerUndo("Set Color", restoring: before)
        }
    }
}
