import AppKit
import SwiftUI
import VaultKit

/// A canvas in the detail area: the board, or why the file can't be shown.
struct CanvasView: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var viewer: CanvasViewer?

    var body: some View {
        Group {
            if let viewer {
                if let loadError = viewer.document.loadError {
                    ContentUnavailableView("Can't Open This Canvas", systemImage: "rectangle.3.group", description: Text(loadError))
                } else if let scene = viewer.scene {
                    CanvasBoard(viewer: viewer, scene: scene, vault: vault)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CanvasMetrics.background)
        .onAppear {
            if viewer == nil {
                viewer = CanvasViewer(item: item, vault: vault)
            }
            #if DEBUG
            EditorDriver.canvas = viewer
            #endif
        }
        // The index sees the file change on disk, from Obsidian or sync, and when the app comes back to the front.
        .onChange(of: vault.indexGeneration) {
            viewer?.reload()
        }
        .focusedSceneValue(\.canvasViewer, viewer)
    }
}

/// The pannable, zoomable board.
struct CanvasBoard: View {
    let viewer: CanvasViewer
    let scene: CanvasScene
    let vault: VaultModel
    @FocusState private var isFocused: Bool

    nonisolated static let coordinateSpace = "canvas-board"
    /// How far an arrow key moves the board, in points. Shift moves four times as far.
    private static let arrowStep: CGFloat = 60
    /// AppKit sends Shift-Tab as this character, which `.tab` doesn't match.
    private static let backtab = KeyEquivalent("\u{19}")

    var body: some View {
        let visible = viewer.visible
        let viewport = viewer.viewport
        let size = viewer.size

        ZStack(alignment: .topLeading) {
            CanvasGrid(viewport: viewport)
                .contextMenu { boardMenu }
            CanvasNodeLayer(nodes: visible.groups, viewport: viewport, size: size) { group in
                groupView(group, zoom: viewport.zoom)
            }
            CanvasEdgeLayer(
                edges: visible.edges,
                outlines: visible.showsContent ? [] : visible.cards,
                selection: visible.showsContent ? nil : viewer.selection,
                viewport: viewport
            )
            if visible.showsContent {
                CanvasNodeLayer(nodes: visible.cards, viewport: viewport, size: size) { card in
                    CanvasCard(
                        node: card,
                        isSelected: viewer.selection == card.id,
                        isLive: viewer.liveLinks.contains(card.id),
                        selectionWidth: viewer.selection == card.id ? CanvasMetrics.selectionWidth(zoom: viewport.zoom) : 0,
                        viewer: viewer,
                        vault: vault
                    )
                    .equatable()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewer.setSize($0) }
        .background(CanvasInput(viewer: viewer, vault: vault))
        .overlay {
            if scene.nodes.isEmpty {
                ContentUnavailableView("Empty Canvas", systemImage: "rectangle.3.group", description: Text("This canvas has no cards yet."))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            CanvasControls(viewer: viewer, problems: scene.canvas.problems)
                .padding(16)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: { viewer.controlsFrame = $0 }
        }
        // Outside the overlays, so the controls' frame is measured in the same space as the board's events.
        .coordinateSpace(.named(Self.coordinateSpace))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        // Edit › Copy (⌘C) copies a text card's Markdown or a link card's address.
        .onCopyCommand(perform: viewer.selectedNode.flatMap(viewer.copiedText).map { text in
            { [NSItemProvider(object: text as NSString)] }
        })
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
    }

    @ViewBuilder
    private func groupView(_ group: CanvasNode, zoom: CGFloat) -> some View {
        if case .group(let label, let background, let style) = group.content {
            CanvasGroupView(
                node: group,
                label: label,
                background: background.flatMap(viewer.file(atPath:)),
                backgroundStyle: style ?? .cover,
                zoom: zoom,
                isSelected: viewer.selection == group.id,
                generation: vault.indexGeneration
            )
            .equatable()
            .contextMenu { CanvasCardMenu(node: group, isLive: false, viewer: viewer) }
        }
    }

    @ViewBuilder
    private var boardMenu: some View {
        Button("Zoom to Fit") { viewer.zoomToFit() }
        Button("Reset Zoom") { viewer.resetZoom() }
    }

    private func handle(_ press: KeyPress) -> Bool {
        let step = Self.arrowStep * (press.modifiers.contains(.shift) ? 4 : 1)
        switch press.key {
        case .tab, Self.backtab:
            // Control-Tab and Option-Tab leave the board, as they leave other views that take Tab.
            guard press.modifiers.isDisjoint(with: [.control, .option]) else { return false }
            return viewer.selectNext(forward: press.key == .tab && !press.modifiers.contains(.shift))
        case .escape:
            guard viewer.selection != nil else { return false }
            viewer.selection = nil
        case .return:
            guard let node = viewer.selectedNode else { return false }
            viewer.activate(node)
        // The arrows move the view over the board, the way they scroll a page.
        case .upArrow: viewer.pan(by: CGSize(width: 0, height: step))
        case .downArrow: viewer.pan(by: CGSize(width: 0, height: -step))
        case .leftArrow: viewer.pan(by: CGSize(width: step, height: 0))
        case .rightArrow: viewer.pan(by: CGSize(width: -step, height: 0))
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
                        .disabled(viewer.selection == nil)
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
