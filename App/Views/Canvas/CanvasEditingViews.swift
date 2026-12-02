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

/// A text card's Markdown, edited in place over the card with the note editor, as in Obsidian: live preview, or
/// source mode when the vault has live preview off, with the link and tag suggestions and the Format menu. Each
/// keystroke reaches the card, and Undo inside the editor takes back typing until the edit ends (see `CardEditing`).
struct CanvasTextEditor: View {
    let id: String
    let viewer: CanvasViewer
    let vault: VaultModel
    /// Made once the editor shows, since the board makes this view again at each keystroke.
    @State private var support: Support?

    var body: some View {
        // A Group would hand `onAppear` to its children, and there are none until it runs.
        ZStack {
            if let support {
                editor(support)
            }
        }
        .onAppear {
            if support == nil {
                support = Support(card: id, viewer: viewer, vault: vault)
            }
        }
    }

    @ViewBuilder
    private func editor(_ support: Support) -> some View {
        let text = Binding(get: { viewer.textOfCard(id) }, set: { viewer.updateEditingText($0) })
        let card = CardEditing(
            zoom: viewer.viewport.zoom,
            caretPoint: support.caretPoint,
            onEnd: { returningFocus in
                // An editor going away for another card's says so too, after that edit has begun.
                if viewer.editing == .card(id) { viewer.endEditing(returningFocus: returningFocus) }
            },
            onAttach: { viewer.cardEditor = $0 }
        )
        if vault.showsMarkdownSource {
            MarkdownEditor(
                text: text, isComposing: .constant(false), spellcheck: vault.config.spellcheck,
                pairing: EditingRules.Pairing(vault.config.app), convertsPastedHTML: vault.config.app.autoConvertHtml,
                vault: vault, notePath: viewer.item.path, card: card
            )
        } else {
            VisualEditor(
                text: text, isComposing: .constant(false), resolver: vault.resolver, notePath: viewer.item.path, vault: vault,
                indexGeneration: vault.indexGeneration, properties: support.properties,
                propertiesDisplay: support.properties.settings.display, spellcheck: vault.config.spellcheck,
                folding: support.folding, foldKinds: vault.foldKinds,
                gutter: GutterOptions(showsLineNumbers: vault.config.showLineNumber, showsIndentGuides: vault.config.showIndentGuide),
                card: card
            ) { link in
                viewer.endEditing(returningFocus: false)
                vault.follow(link, from: viewer.item.path)
            }
        }
    }

    /// What the note editor needs that a canvas doesn't keep: the properties settings, which decide whether the
    /// frontmatter folds, the card's folds, and where in the editor the double-click that began the edit landed.
    private struct Support {
        let properties: PropertiesPanelModel
        let folding: NoteFolding
        let caretPoint: CGPoint?

        init(card id: String, viewer: CanvasViewer, vault: VaultModel) {
            let settings = PropertySettings(root: vault.root)
            settings.readFiles()
            properties = PropertiesPanelModel(settings: settings, notePath: viewer.item.path, resolver: vault.resolver)
            // Obsidian keeps a card's folds under a link to the card: the canvas's path and the card's id.
            folding = NoteFolding(path: { "\(viewer.item.path)#^\(id)" }, vault: vault)
            caretPoint = viewer.caretPoint.flatMap { point in
                viewer.editingFrame.map { CGPoint(x: point.x - $0.minX, y: point.y - $0.minY) }
            }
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
