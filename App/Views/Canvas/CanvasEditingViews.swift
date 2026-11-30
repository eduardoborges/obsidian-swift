import AppKit
import SwiftUI
import VaultKit

/// What the board draws while editing, over the cards and in view points: the selection box, the lines where a
/// dragged card lines up with others, the connection being dragged out, and the handles of the card under the
/// pointer.
struct CanvasEditingOverlay: View {
    let viewer: CanvasViewer

    var body: some View {
        let viewport = viewer.viewport
        let size = viewer.size
        Canvas { context, _ in
            let accent = Color.accentColor
            if let marquee = viewer.marquee {
                let rect = viewport.viewRect(marquee, in: size)
                context.fill(Path(rect), with: .color(accent.opacity(0.12)))
                context.stroke(Path(rect), with: .color(accent), lineWidth: 1)
            }
            for guide in viewer.guides {
                var line = Path()
                switch guide.axis {
                case .vertical:
                    line.move(to: viewport.viewPoint(CGPoint(x: guide.position, y: guide.start), in: size))
                    line.addLine(to: viewport.viewPoint(CGPoint(x: guide.position, y: guide.end), in: size))
                case .horizontal:
                    line.move(to: viewport.viewPoint(CGPoint(x: guide.start, y: guide.position), in: size))
                    line.addLine(to: viewport.viewPoint(CGPoint(x: guide.end, y: guide.position), in: size))
                }
                context.stroke(line, with: .color(.pink), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let pending = viewer.pendingConnection, let source = viewer.scene?.node(withID: pending.from) {
                drawPending(pending, from: source, in: &context, viewport: viewport, size: size)
            }
            for node in viewer.nodesWithHandles {
                // No bigger than the area that grabs it, which shrinks on a card that's small on screen.
                let radius = min(5, viewer.handleRadius(of: node))
                for side in CanvasSide.allCases {
                    let center = viewer.handlePoint(of: node, side: side)
                    let dot = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: dot), with: .color(CanvasMetrics.background))
                    context.stroke(Path(ellipseIn: dot), with: .color(accent), lineWidth: 2)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The connection on its way: a curve out of the side, to the side it would meet or to the pointer.
    private func drawPending(
        _ pending: CanvasPendingConnection, from source: CanvasNode, in context: inout GraphicsContext,
        viewport: CanvasViewport, size: CGSize
    ) {
        let start = viewport.viewPoint(source.anchor(on: pending.side), in: size)
        let target = pending.target.flatMap { target in viewer.scene?.node(withID: target.node).map { ($0, target.side) } }
        let end = target.map { viewport.viewPoint($0.0.anchor(on: $0.1), in: size) } ?? viewport.viewPoint(pending.point, in: size)
        let reach = min(max(hypot(end.x - start.x, end.y - start.y) / 2, 40), 120)
        var path = Path()
        path.move(to: start)
        path.addCurve(
            to: end,
            control1: start.offset(reach, toward: pending.side),
            control2: target.map { end.offset(reach, toward: $0.1) } ?? end
        )
        context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
        if let target {
            let rect = viewport.viewRect(target.0.frame, in: size).insetBy(dx: -3, dy: -3)
            context.stroke(Path(roundedRect: rect, cornerRadius: CanvasMetrics.cornerRadius * viewport.zoom + 3), with: .color(.accentColor), lineWidth: 2)
        }
    }
}

private extension CGPoint {
    func offset(_ distance: CGFloat, toward side: CanvasSide) -> CGPoint {
        switch side {
        case .top: CGPoint(x: x, y: y - distance)
        case .right: CGPoint(x: x + distance, y: y)
        case .bottom: CGPoint(x: x, y: y + distance)
        case .left: CGPoint(x: x - distance, y: y)
        }
    }
}

/// A text card's Markdown, edited in place over the card at the board's zoom. Escape, a click outside or the
/// keyboard moving elsewhere ends the edit, and Undo inside it takes back typing until then.
struct CanvasTextEditor: NSViewRepresentable {
    let text: String
    let zoom: CGFloat
    let tint: Color?
    let onChange: (String) -> Void
    /// Called with `true` for Escape, which gives the board the keyboard back, and `false` when the keyboard went
    /// somewhere else.
    let onEnd: (_ returningFocus: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = NSTextView(usingTextLayoutManager: true)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator
        textView.string = text
        textView.setAccessibilityLabel("Card text")

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        context.coordinator.parent = self
        apply(zoom: zoom, to: textView)
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if context.coordinator.zoom != zoom {
            apply(zoom: zoom, to: textView)
            context.coordinator.zoom = zoom
        }
        // Undo outside the editor can change the text, which then shows here.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
        }
    }

    private func apply(zoom: CGFloat, to textView: NSTextView) {
        let font = NSFont.systemFont(ofSize: Typography.bodySize * zoom)
        textView.font = font
        textView.typingAttributes[.font] = font
        // With the line's own padding, the text starts where the card's text does when it isn't edited.
        textView.textContainer?.lineFragmentPadding = 5 * zoom
        textView.textContainerInset = NSSize(width: 15 * zoom, height: 16 * zoom)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CanvasTextEditor?
        var zoom: CGFloat = 0
        /// Typing undoes on a stack of its own, so the window's stack gets the whole edit as one step when it ends.
        private let undoManager = UndoManager()

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, !textView.hasMarkedText() else { return }
            parent?.onChange(textView.string)
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent?.onEnd(true)
                return true
            }
            return false
        }

        /// The text view gave up the keyboard, to the sidebar or another field.
        func textDidEndEditing(_ notification: Notification) {
            parent?.onEnd(false)
        }
    }
}

/// A connection's label or a group's name, edited in a field over the board. Return keeps it. Escape keeps a
/// connection's label too, as Obsidian's help says, and drops a group's new name.
struct CanvasLabelField: View {
    @Bindable var viewer: CanvasViewer
    let prompt: String
    let keepsOnEscape: Bool
    @FocusState private var hasFocus: Bool

    var body: some View {
        TextField(prompt, text: $viewer.labelDraft, prompt: Text(prompt))
            .textFieldStyle(.roundedBorder)
            .focused($hasFocus)
            .onSubmit { viewer.endEditing() }
            .onExitCommand { viewer.endEditing(committing: keepsOnEscape) }
            .onAppear { hasFocus = true }
            .onChange(of: hasFocus) { _, focused in
                // Clicking elsewhere in the window keeps the label, as in Obsidian, and leaves the keyboard there.
                if !focused, viewer.editing != nil { viewer.endEditing(returningFocus: false) }
            }
    }
}

/// The bar at the bottom of the board that adds cards, as in Obsidian. A sheet asks for the file or the page.
struct CanvasToolbar: View {
    let viewer: CanvasViewer

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 2) {
                Button("Add Text Card", systemImage: "doc.plaintext") { viewer.addTextCard() }
                    .help("Add a text card (or double-click the canvas)")
                Button("Add Note from Vault", systemImage: "doc.text") { viewer.sheet = .addFiles(.notes, at: viewer.viewCenter) }
                    .help("Add a card for a note from the vault")
                Button("Add Media from Vault", systemImage: "photo") { viewer.sheet = .addFiles(.media, at: viewer.viewCenter) }
                    .help("Add a card for an image, PDF, audio or video from the vault")
                Button("Add Web Page", systemImage: "globe") { viewer.sheet = .webPage(at: viewer.viewCenter) }
                    .help("Add a card for a web page")
                Button(viewer.selectedNodes.isEmpty ? "Add Group" : "Group Selection", systemImage: "rectangle.dashed") {
                    if viewer.selectedNodes.isEmpty { viewer.addGroup() } else { viewer.groupSelection() }
                }
                .help(viewer.selectedNodes.isEmpty ? "Add an empty group" : "Group the selected cards (⌃⌘G)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.large)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Add to canvas")
    }
}

/// Floats over the board when the canvas changed on disk while it had edits that aren't saved, like the note's.
struct CanvasConflictBanner: View {
    let viewer: CanvasViewer

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("This canvas changed outside the app while you were editing it.")
            Spacer()
            Button("Use Version on Disk") { viewer.useVersionOnDisk() }
                .help("Drop the changes made here and show the canvas as it is on disk")
            Button("Keep Mine") { viewer.document.keepMyVersion() }
                .buttonStyle(.borderedProminent)
                .help("Write the canvas as it is here over the version on disk")
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }
}

/// Read-Only, Snap to Grid and Snap to Objects, in the Canvas menu and the board's settings menu.
struct CanvasSettingsToggles: View {
    @Bindable var viewer: CanvasViewer

    var body: some View {
        // A canvas the app can't save without dropping entries stays read-only.
        Toggle("Read-Only", isOn: Binding(
            get: { viewer.isReadOnly || !viewer.document.canBeSaved },
            set: { viewer.isReadOnly = $0 }
        ))
        .disabled(!viewer.document.canBeSaved)
        Toggle("Snap to Grid", isOn: $viewer.snapsToGrid)
        Toggle("Snap to Objects", isOn: $viewer.snapsToObjects)
    }
}
