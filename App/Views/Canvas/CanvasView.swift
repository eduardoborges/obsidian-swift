import AppKit
import SwiftUI
import VaultKit

/// A canvas in the detail area: the board, or why the file can't be shown.
struct CanvasView: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var viewer: CanvasViewer?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        // A Group would hand these modifiers to its children, and there are none until `onAppear` makes the
        // viewer, so `onAppear` would never run.
        ZStack {
            if let viewer {
                if let loadError = viewer.document.loadError {
                    ContentUnavailableView("Can't Open This Canvas", systemImage: "rectangle.3.group", description: Text(loadError))
                } else if let scene = viewer.scene {
                    CanvasBoard(viewer: viewer, scene: scene, vault: vault)
                        .safeAreaInset(edge: .top, spacing: 0) { banner(viewer) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CanvasMetrics.background)
        .onAppear {
            if viewer == nil {
                // The window's stack may still hold typing from the note shown before. Its text view is gone, so
                // undoing that would change nothing on screen.
                undoManager?.removeAllActions()
                viewer = CanvasViewer(item: item, vault: vault)
            }
            viewer?.undoManager = undoManager
            vault.openCanvas = viewer
            #if DEBUG
            EditorDriver.canvas = viewer
            #endif
            focusPendingCard()
        }
        // A search result or a backlink can point at a card of the canvas already on screen.
        .onChange(of: vault.pendingCanvasCard) {
            focusPendingCard()
        }
        .onChange(of: undoManager) { _, undoManager in
            viewer?.undoManager = undoManager
        }
        .onDisappear {
            if vault.openCanvas === viewer { vault.openCanvas = nil }
            switch viewer?.close() {
            case .copied(let copy):
                vault.reloadTree()
                vault.errorMessage = "Your changes to “\(item.name)” couldn't be saved to the file, so they were kept in “\(copy.deletingPathExtension().lastPathComponent)”."
            case .lost(let reason):
                vault.errorMessage = "Your changes to “\(item.name)” couldn't be saved to the file or kept in a copy: \(reason)"
            case nil:
                break
            }
        }
        // The index sees the file change on disk, from Obsidian or sync, and when the app comes back to the front.
        .onChange(of: vault.indexGeneration) {
            viewer?.reload()
        }
        // Edits go to the file before another app can look at it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            viewer?.document.saveIfNeeded()
        }
        // SwiftUI doesn't run `onDisappear` when the app quits, so edits the file can't take, after a conflict,
        // go to a conflicted copy here.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            viewer?.close()
        }
        .focusedSceneValue(\.canvasViewer, viewer)
    }

    private func focusPendingCard() {
        guard let viewer, let pending = vault.pendingCanvasCard, pending.path == item.path else { return }
        vault.pendingCanvasCard = nil
        viewer.focus(card: pending.card, line: pending.line)
    }

    @ViewBuilder
    private func banner(_ viewer: CanvasViewer) -> some View {
        if viewer.document.hasConflict {
            CanvasConflictBanner(viewer: viewer)
        } else if let saveError = viewer.document.saveError {
            Label("Couldn't save: \(saveError)", systemImage: "exclamationmark.triangle.fill")
                .padding(12)
                .glassEffect(in: .rect(cornerRadius: 14))
                .padding(.horizontal)
                .padding(.top, 8)
        }
    }
}

/// The pannable, zoomable board, and what edits it in place.
struct CanvasBoard: View {
    @Bindable var viewer: CanvasViewer
    let scene: CanvasScene
    let vault: VaultModel
    @FocusState private var isFocused: Bool
    @State private var isDropTargeted = false

    /// What the empty board says: how to add the first card, or why it can't be added now.
    private var emptyCanvasHint: String {
        if viewer.isEditable {
            return "Double-click to add a text card, or add one from the bar below."
        }
        return viewer.readOnlyReason ?? "This canvas has no cards yet."
    }

    nonisolated static let coordinateSpace = "canvas-board"
    /// How far an arrow key moves the board, in points. Shift moves four times as far.
    private static let arrowStep: CGFloat = 60
    /// AppKit sends Shift-Tab as this character, which `.tab` doesn't match.
    private static let backtab = KeyEquivalent("\u{19}")

    var body: some View {
        let visible = viewer.visible
        let viewport = viewer.viewport
        let size = viewer.size

        let isEditable = viewer.isEditable

        ZStack(alignment: .topLeading) {
            CanvasGrid(viewport: viewport)
            CanvasNodeLayer(nodes: visible.groups, viewport: viewport, size: size) { group in
                groupView(group, zoom: viewport.zoom)
            }
            CanvasEdgeLayer(
                edges: visible.edges,
                outlines: visible.showsContent ? [] : visible.cards,
                selection: visible.showsContent ? [] : viewer.selectedNodes,
                selectedEdges: viewer.selectedEdges,
                viewport: viewport
            )
            if visible.showsContent {
                CanvasNodeLayer(nodes: visible.cards, viewport: viewport, size: size) { card in
                    let isSelected = viewer.selectedNodes.contains(card.id)
                    CanvasCard(
                        node: card,
                        isSelected: isSelected,
                        isLive: viewer.liveLinks.contains(card.id),
                        scroll: viewer.cardScroll?.card == card.id ? viewer.cardScroll : nil,
                        selectionWidth: isSelected ? CanvasMetrics.selectionWidth(zoom: viewport.zoom) : 0,
                        isEditable: isEditable,
                        viewer: viewer,
                        vault: vault
                    )
                    .equatable()
                }
                // Only with the cards' content, so a board zoomed far out doesn't make an element per line.
                CanvasEdgeAccessibility(viewer: viewer, edges: visible.uniqueEdges, viewport: viewport, size: size)
            }
            CanvasEditingOverlay(viewer: viewer)
            editor
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewer.setSize($0) }
        .background(CanvasInput(viewer: viewer, vault: vault))
        .overlay {
            if scene.nodes.isEmpty {
                ContentUnavailableView("Empty Canvas", systemImage: "rectangle.3.group", description: Text(emptyCanvasHint))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            CanvasControls(viewer: viewer, problems: scene.canvas.problems)
                .padding(16)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: { viewer.controlsFrame = $0 }
        }
        .overlay(alignment: .bottom) {
            if viewer.isEditable {
                CanvasToolbar(viewer: viewer)
                    .padding(16)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: { viewer.toolbarFrame = $0 }
                    .onDisappear { viewer.toolbarFrame = .zero }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        // Files from Finder, and web addresses from a browser, become cards where they land.
        .dropDestination(for: URL.self) { urls, location in
            viewer.drop(urls, atViewPoint: location)
        } isTargeted: { isDropTargeted = $0 && viewer.isEditable }
        .sheet(item: $viewer.sheet) { sheet in
            CanvasSheetView(sheet: sheet, viewer: viewer, vault: vault)
        }
        // Outside the overlays, so the controls' frame is measured in the same space as the board's events.
        .coordinateSpace(.named(Self.coordinateSpace))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        // Edit › Cut, Copy and Paste (⌘X, ⌘C, ⌘V) work on cards, in the clipboard format Obsidian's canvas uses.
        .onCommand(#selector(NSText.cut(_:)), perform: viewer.canCut ? { viewer.cutSelection(to: .general) } : nil)
        .onCommand(#selector(NSText.copy(_:)), perform: viewer.canCopy ? { viewer.copySelection(to: .general) } : nil)
        .onCommand(#selector(NSText.paste(_:)), perform: viewer.canPaste ? { viewer.paste(from: .general) } : nil)
        // Delete, Backspace and Edit › Delete remove the selection, and Edit › Select All (⌘A) takes every card.
        // Neither acts while a label is edited in a field on the board, whose keys pass through here.
        .onDeleteCommand(perform: viewer.isEditable && viewer.hasSelection && viewer.editing == nil ? { viewer.removeSelection() } : nil)
        .onCommand(#selector(NSResponder.selectAll(_:))) { viewer.selectAll() }
        .onKeyPress(keys: [.tab, Self.backtab, .escape, .return, .upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            handle(press) ? .handled : .ignored
        }
        .onChange(of: viewer.focusRequests) { isFocused = true }
        .onChange(of: isFocused) { viewer.boardHasFocus = isFocused }
        .onDisappear { viewer.boardHasFocus = false }
        .onAppear(perform: takePendingFocus)
        .onChange(of: vault.pendingFocus, takePendingFocus)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas \(viewer.item.name)")
        // The empty canvas's context menu, for VoiceOver. A click opens it where it lands (see `CanvasInputView`).
        .accessibilityActions {
            if viewer.isEditable {
                CanvasAddMenu(viewer: viewer)
            }
            Button("Select All") { viewer.selectAll() }
            Button("Zoom to Fit") { viewer.zoomToFit() }
            Button("Reset Zoom") { viewer.resetZoom() }
            if viewer.canExportImage {
                Button("Export as Image…") { viewer.sheet = .exportImage }
            }
        }
    }

    @ViewBuilder
    private func groupView(_ group: CanvasNode, zoom: CGFloat) -> some View {
        if case .group(let label, let background, let style) = group.content {
            CanvasGroupView(
                node: group,
                label: viewer.editing == .groupLabel(group.id) ? nil : label,
                background: background.flatMap(viewer.file(atPath:)),
                backgroundStyle: style ?? .cover,
                zoom: zoom,
                isSelected: viewer.selectedNodes.contains(group.id),
                generation: vault.indexGeneration
            )
            .equatable()
            .contextMenu {
                CanvasCardMenu(node: group, isLive: false, viewer: viewer)
                if viewer.selectedNodes.contains(group.id) {
                    Divider()
                    CanvasEditMenu(viewer: viewer)
                }
            }
        }
    }

    /// The edit in place: a text card's editor over the card, or a field for a connection's label or a group's name.
    @ViewBuilder
    private var editor: some View {
        if let editing = viewer.editing, let frame = viewer.editingFrame {
            switch editing {
            case .card(let id):
                let node = scene.node(withID: id)
                CanvasTextEditor(
                    text: viewer.textOfCard(id),
                    zoom: viewer.viewport.zoom,
                    tint: node?.tint,
                    onChange: { viewer.updateEditingText($0) },
                    onEnd: { returningFocus in
                        // An editor going away for another card's says so too, after that edit has begun.
                        if viewer.editing == .card(id) { viewer.endEditing(returningFocus: returningFocus) }
                    }
                )
                // A text view of its own for each card, so typing in one never undoes into another's text.
                .id(id)
                .background((node?.tint?.opacity(0.08) ?? .clear))
                .background(CanvasMetrics.background)
                .clipShape(.rect(cornerRadius: CanvasMetrics.cornerRadius * viewer.viewport.zoom))
                .overlay(
                    RoundedRectangle(cornerRadius: CanvasMetrics.cornerRadius * viewer.viewport.zoom)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                )
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            case .edgeLabel:
                CanvasLabelField(viewer: viewer, prompt: "Label", keepsOnEscape: true)
                    .frame(width: frame.width)
                    .offset(x: frame.minX, y: frame.minY)
            case .groupLabel:
                CanvasLabelField(viewer: viewer, prompt: "Group name", keepsOnEscape: false)
                    .frame(width: frame.width)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    private func handle(_ press: KeyPress) -> Bool {
        // A label field on the board keeps its own keys.
        guard viewer.editing == nil else { return false }
        let step = Self.arrowStep * (press.modifiers.contains(.shift) ? 4 : 1)
        // With cards selected on a canvas that can change, the arrows move them a unit at a time, ten with Shift,
        // and with Option make them bigger or smaller.
        let nudge = viewer.isEditable && !viewer.selectedNodes.isEmpty
        let resize = nudge && press.modifiers.contains(.option)
        let unit = press.modifiers.contains(.shift) ? 10 : 1
        switch press.key {
        case .tab, Self.backtab:
            // Control-Tab and Option-Tab leave the board, as they leave other views that take Tab.
            guard press.modifiers.isDisjoint(with: [.control, .option]) else { return false }
            return viewer.selectNext(forward: press.key == .tab && !press.modifiers.contains(.shift))
        case .escape:
            guard viewer.hasSelection else { return false }
            viewer.selection = nil
        case .return:
            if let edge = viewer.selectedEdge, viewer.isEditable {
                viewer.beginEditing(.edgeLabel(edge.id))
                return true
            }
            guard let node = viewer.selectedNode else { return false }
            switch node.content {
            case .text where viewer.isEditable: viewer.beginEditing(.card(node.id))
            case .group where viewer.isEditable: viewer.beginEditing(.groupLabel(node.id))
            default: viewer.activate(node)
            }
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            let (dx, dy) = switch press.key {
            case .upArrow: (0, -1)
            case .downArrow: (0, 1)
            case .leftArrow: (-1, 0)
            default: (1, 0)
            }
            if resize {
                viewer.resizeSelection(width: dx * unit, height: dy * unit)
            } else if nudge {
                viewer.nudgeSelection(x: dx * unit, y: dy * unit)
            } else {
                viewer.pan(by: CGSize(width: -CGFloat(dx) * step, height: -CGFloat(dy) * step))
            }
        default: return false
        }
        return true
    }

    private func takePendingFocus() {
        guard vault.pendingFocus == viewer.item.path else { return }
        vault.pendingFocus = nil
        // A view that appears in the same update that closes the quick switcher loses the keyboard to it, so
        // the focus is requested again until it sticks.
        Task {
            for _ in 0..<10 where !isFocused {
                isFocused = true
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// The floating zoom controls, and what the app couldn't read in the file.
struct CanvasControls: View {
    @Bindable var viewer: CanvasViewer
    let problems: [CanvasProblem]

    private static let percentages: [CGFloat] = [0.25, 0.5, 1, 2]

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 2) {
                if !problems.isEmpty {
                    Button {
                        viewer.showsProblems.toggle()
                    } label: {
                        Label("^[\(problems.count) Problem](inflect: true)", systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.orange)
                    }
                    .help("Show what the app couldn't read in this canvas (View › Show Canvas Problems)")
                    .popover(isPresented: $viewer.showsProblems, arrowEdge: .top) {
                        CanvasProblemList(problems: problems)
                            .padding()
                    }
                    Divider().frame(height: 16)
                }
                Button("Zoom Out", systemImage: "minus") { viewer.zoomOut() }
                    .help("Zoom out (⌘-)")
                    .disabled(!viewer.canZoomOut)
                Menu {
                    ForEach(Self.percentages, id: \.self) { zoom in
                        Button("\(Int(zoom * 100))%") { viewer.setZoom(zoom) }
                    }
                    Divider()
                    Button("Zoom to Fit") { viewer.zoomToFit() }
                    Button("Zoom to Selection") { viewer.zoomToSelection() }
                        .disabled(!viewer.hasSelection)
                } label: {
                    Text(percentage)
                        .monospacedDigit()
                        .frame(minWidth: 44)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Zoom level")
                .accessibilityLabel("Zoom")
                .accessibilityValue(percentage)
                Button("Zoom In", systemImage: "plus") { viewer.zoomIn() }
                    .help("Zoom in (⌘+)")
                    .disabled(!viewer.canZoomIn)
                Divider().frame(height: 16)
                Button("Zoom to Fit", systemImage: "arrow.up.left.and.arrow.down.right") { viewer.zoomToFit() }
                    .help("Zoom to fit (⇧1)")
                Menu {
                    CanvasSettingsToggles(viewer: viewer)
                } label: {
                    Label("Canvas Settings", systemImage: viewer.isEditable ? "gearshape" : "lock.fill")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(viewer.readOnlyReason ?? "Read-only and snapping (Canvas menu)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.large)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private var percentage: String {
        "\(Int((viewer.viewport.zoom * 100).rounded()))%"
    }
}

/// The first few problems in the file, so a broken canvas says what's wrong with it.
struct CanvasProblemList: View {
    let problems: [CanvasProblem]
    private let shown = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This canvas has parts the app can't read or show. They stay in the file as written.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(problems.prefix(shown).enumerated()), id: \.offset) { _, problem in
                Label(problem.description, systemImage: problem.preventsSaving ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(problem.preventsSaving ? .red : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if problems.count > shown {
                Text("^[\(problems.count - shown) more problem](inflect: true)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: 420, alignment: .leading)
    }
}
