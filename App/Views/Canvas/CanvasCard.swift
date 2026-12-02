import SwiftUI
import VaultKit

/// A card at full detail, laid out in canvas units: text, a file, a web page or a node of a type the app
/// doesn't know. Its content scrolls once the card is selected, as in Obsidian.
///
/// Equatable, so a pan, which moves the layer the card sits in, doesn't lay out its Markdown again.
struct CanvasCard: View, Equatable {
    let node: CanvasNode
    let isSelected: Bool
    let isLive: Bool
    /// The selection ring's width in canvas units, 2 points on screen.
    let selectionWidth: CGFloat
    /// Passed in rather than read from the viewer, which would redraw every card at each step of a drag.
    let isEditable: Bool
    let viewer: CanvasViewer
    let vault: VaultModel

    var body: some View {
        content
            .modifier(CanvasCardChrome(node: node, selectionWidth: isSelected ? selectionWidth : nil))
            // For VoiceOver. A click opens the menu the board builds where it lands (see `CanvasInputView`).
            .contextMenu {
                CanvasCardMenu(node: node, isLive: isLive, viewer: viewer)
                if isSelected {
                    Divider()
                    CanvasEditMenu(viewer: viewer)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(node.accessibilityTitle)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityActions {
                Button("Select") { viewer.selection = node.id }
                if let actionName {
                    Button(actionName) { viewer.activate(node) }
                }
                if case .text = node.content, isEditable {
                    Button("Edit") { viewer.beginEditing(.card(node.id)) }
                }
                if isEditable {
                    Button("Remove") {
                        viewer.selection = node.id
                        viewer.removeSelection()
                    }
                }
            }
    }

    /// The layer places the card, so a card that only moved doesn't lay out its content again during a drag.
    static func == (lhs: Self, rhs: Self) -> Bool {
        var left = lhs.node, right = rhs.node
        (left.x, left.y, right.x, right.y) = (0, 0, 0, 0)
        return left == right && lhs.isSelected == rhs.isSelected && lhs.isLive == rhs.isLive && lhs.isEditable == rhs.isEditable
            && lhs.selectionWidth == rhs.selectionWidth && lhs.viewer === rhs.viewer && lhs.vault === rhs.vault
    }

    /// What Return does to the card, for VoiceOver. Text cards and unknown ones do nothing beyond selecting.
    private var actionName: String? {
        switch node.content {
        case .file: "Open"
        case .link(let address): CanvasViewer.loadableURL(address) == nil ? "Open in Browser" : "Load Page"
        case .text, .group, .unknown: nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch node.content {
        case .text(let text):
            CanvasMarkdown(
                blocks: viewer.blocks(forMarkdown: text),
                context: BlockContext(resolver: vault.resolver, notePath: viewer.item.path, vault: vault),
                onOverflowChange: { viewer.setOverflows(node.id, $0) }
            )
        case .file(let path, let subpath):
            CanvasFileContent(id: node.id, path: path, subpath: subpath, viewer: viewer, vault: vault)
        case .link(let address):
            CanvasLinkContent(id: node.id, address: address, isLive: isLive, viewer: viewer)
        case .unknown(let type):
            CanvasUnknownContent(type: type)
        case .group:
            EmptyView()
        }
    }

}

/// A card's size, its tint over the board's color, its border, the selection ring and the label above a file or
/// web page card. On the board and in an exported picture alike.
struct CanvasCardChrome: ViewModifier {
    let node: CanvasNode
    /// The selection ring's width in canvas units, or `nil` for a card that isn't selected.
    var selectionWidth: CGFloat?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CanvasMetrics.cornerRadius)
        let tint = node.tint
        content
            .frame(width: CGFloat(node.width), height: CGFloat(node.height))
            .background(tint?.opacity(0.08) ?? .clear)
            .background(CanvasMetrics.background)
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint ?? CanvasMetrics.defaultColor.opacity(0.45), style: border))
            .overlay {
                if let selectionWidth {
                    shape.inset(by: -selectionWidth * 1.5)
                        .stroke(Color.accentColor, lineWidth: selectionWidth)
                }
            }
            .overlay(alignment: .topLeading) {
                if let label = node.labelText, node.isFileOrLink {
                    Text(label)
                        .font(.system(size: CanvasMetrics.cardLabelSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: CGFloat(node.width), height: CanvasMetrics.cardLabelHeight, alignment: .leading)
                        .offset(y: -CanvasMetrics.cardLabelHeight)
                        .help(node.isLink ? "Double-click or ⌘-click to open in the browser" : "Double-click or ⌘-click to open")
                }
            }
    }

    private var border: StrokeStyle {
        if case .unknown = node.content {
            return StrokeStyle(lineWidth: CanvasMetrics.borderWidth, dash: [6, 4])
        }
        return StrokeStyle(lineWidth: CanvasMetrics.borderWidth)
    }
}

/// A node of a type the app doesn't know, or of no type at all.
struct CanvasUnknownContent: View {
    let type: String

    private var message: String {
        type.isEmpty ? "This card has no type." : "This app can't show cards of type “\(type)”."
    }

    var body: some View {
        // A small card drops the icon, then shrinks the text, so the whole message still fits.
        ViewThatFits(in: .vertical) {
            VStack(spacing: 8) {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 28))
                Text(message)
            }
            Text(message)
                .minimumScaleFactor(0.5)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(message)
    }
}

/// What a card or group can do, in its context menu and under File › Canvas Card.
struct CanvasCardMenu: View {
    let node: CanvasNode
    let isLive: Bool
    let viewer: CanvasViewer

    var body: some View {
        switch node.content {
        case .text:
            Button("Copy Text") { viewer.copy(node) }
        case .file(let path, _):
            if let file = viewer.file(atPath: path) {
                Button("Open") { viewer.open(node) }
                Button("Open in Default App") { NSWorkspace.shared.open(file.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            } else {
                Text("“\(path)” isn't in the vault")
            }
        case .link(let address):
            if isLive {
                Button("Show Page Title") { viewer.setLive(node.id, false) }
            } else if CanvasViewer.loadableURL(address) != nil {
                Button("Load Page") { viewer.setLive(node.id, true) }
            }
            Button("Open in Browser") { viewer.openInBrowser(address) }
            Button("Copy Link") { viewer.copy(node) }
        case .group:
            Button("Zoom to Group") { viewer.zoomToGroup(node) }
        case .unknown:
            EmptyView()
        }
        if !node.isGroup {
            Divider()
            Button("Zoom to Card") {
                viewer.selection = node.id
                viewer.zoomToSelection()
            }
        }
    }
}

extension CanvasNode {
    var isFileOrLink: Bool {
        switch content {
        case .file, .link: true
        default: false
        }
    }

    var isLink: Bool {
        if case .link = content { true } else { false }
    }
}

/// Markdown in a card, drawn with reading view's blocks and scrolled inside the card. `anchor` scrolls to a
/// heading or a block when the card appears, and `onOverflowChange` hears whether the text is taller than the
/// card.
struct CanvasMarkdown: View {
    enum Anchor: Equatable {
        case heading(String)
        /// The top-level block, by its index in `ReadingModel.blocks(for:)`.
        case block(Int)
    }

    let blocks: [Block]
    let context: BlockContext
    var anchor: Anchor?
    @Environment(\.typography) private var typography
    var onOverflowChange: (Bool) -> Void = { _ in }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                BlockStack(blocks: blocks, context: context, identifiesBlocks: true)
                    .font(.system(size: typography.bodySize))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }
            .task(id: anchor) {
                switch anchor {
                case .heading(let heading): proxy.scrollTo(HeadingID(heading), anchor: .top)
                case .block(let index): proxy.scrollTo(BlockID(index: index), anchor: .top)
                case nil: break
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                    > geometry.containerSize.height + 0.5
            } action: { _, overflows in
                onOverflowChange(overflows)
            }
            .onDisappear { onOverflowChange(false) }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let link = NoteLink(url: url) else { return .systemAction }
            open(link)
            return .handled
        })
    }

    /// Follows a link from the note or canvas that holds it, as Obsidian resolves it.
    private func open(_ link: NoteLink) {
        guard let vault = context.vault else { return }
        let resolver = context.resolver
        switch link {
        case .wiki(let wikiLink):
            guard let item = resolver.resolve(wikiLink, from: context.notePath) else {
                NSSound.beep()
                return
            }
            vault.openEmbedded(item, subpath: wikiLink.heading)
        case .path(let path):
            guard let item = resolver.resolve(markdownPath: path, from: context.notePath) else {
                NSSound.beep()
                return
            }
            vault.reveal(item)
        case .uri, .tag:
            vault.follow(link, from: context.notePath)
        }
    }
}

/// A file card: a note's text, an image, the embed view another part of the app registers for the file's
/// kind, or a chip with the file's name.
struct CanvasFileContent: View {
    let id: String
    let path: String
    let subpath: String?
    let viewer: CanvasViewer
    let vault: VaultModel

    var body: some View {
        if let file = viewer.file(atPath: path) {
            let kind = EmbedKind(file: file)
            switch kind {
            case .note:
                CanvasNoteContent(id: id, file: file, subpath: subpath, viewer: viewer, vault: vault)
            case .image:
                CanvasImageContent(file: file, generation: vault.indexGeneration)
            default:
                // PDFs, media and bases show as their embeds do, once a view for the kind is registered.
                if let view = EmbedViews.registered[kind] {
                    view(request(for: file))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .environment(\.embedFillsFrame, true)
                } else {
                    CanvasFileChip(name: file.url.lastPathComponent, kind: kind.title, symbol: kind.symbol)
                }
            }
        } else {
            CanvasFileChip(name: path, kind: "Missing file", symbol: "questionmark.folder", isMissing: true)
        }
    }

    private func request(for file: VaultItem) -> EmbedRequest {
        let link = WikiLink(target: file.path, heading: subpath.map(CanvasViewer.withoutHash), isEmbed: true)
        return EmbedRequest(
            embed: Embed(link),
            file: file,
            context: BlockContext(resolver: vault.resolver, notePath: viewer.item.path, vault: vault)
        )
    }
}

/// A note in a card, kept current as the note changes. A `#heading` or `#^block` subpath scrolls there: the
/// whole note shows, since the app can't cut out a section yet.
struct CanvasNoteContent: View {
    let id: String
    let file: VaultItem
    let subpath: String?
    let viewer: CanvasViewer
    let vault: VaultModel
    @State private var blocks: [Block]?
    @State private var anchor: CanvasMarkdown.Anchor?
    /// The subpath `anchor` was worked out for, so narrowing the card to another heading scrolls there.
    @State private var anchoredSubpath: String??
    @State private var failed = false

    private struct Reload: Hashable {
        let path: String
        let subpath: String?
        let generation: Int
    }

    var body: some View {
        Group {
            if let blocks {
                CanvasMarkdown(
                    blocks: blocks,
                    context: BlockContext(resolver: vault.resolver, notePath: file.path, vault: vault),
                    anchor: anchor,
                    onOverflowChange: { viewer.setOverflows(id, $0) }
                )
            } else if failed {
                CanvasFileChip(name: file.url.lastPathComponent, kind: "Can't read this note", symbol: "doc.badge.ellipsis", isMissing: true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: Reload(path: file.path, subpath: subpath, generation: vault.indexGeneration)) {
            guard let text = await viewer.text(of: file) else {
                failed = true
                return
            }
            let parsed = viewer.blocks(ofNote: file.path, text: text)
            if parsed != blocks {
                blocks = parsed
            }
            if anchor == nil || anchoredSubpath != .some(subpath) {
                anchor = Self.anchor(for: subpath, in: text)
                anchoredSubpath = .some(subpath)
            }
            failed = false
        }
    }

    /// Where a subpath points in the note. A heading scrolls by its text, a block by the top-level block its
    /// `^id` names.
    static func anchor(for subpath: String?, in text: String) -> CanvasMarkdown.Anchor? {
        guard let subpath, let parsed = LinkSubpath(CanvasViewer.withoutHash(subpath)) else { return nil }
        switch parsed {
        case .headings(let headings):
            return headings.last.map(CanvasMarkdown.Anchor.heading)
        case .block(let id):
            return ReadingModel.blockIndex(ofBlockID: id, in: text).map(CanvasMarkdown.Anchor.block)
        }
    }
}

/// An image card: the whole picture, as large as the card allows.
struct CanvasImageContent: View {
    let file: VaultItem
    let generation: Int
    @State private var image: LoadedImage?
    @State private var failed = false

    private struct Reload: Hashable {
        let url: URL
        let generation: Int
    }

    var body: some View {
        Group {
            if let image {
                EmbedPicture(image: image)
                    .aspectRatio(image.naturalSize, contentMode: .fit)
                    .accessibilityLabel(file.url.lastPathComponent)
                    .accessibilityAddTraits(.isImage)
            } else if failed {
                CanvasFileChip(name: file.url.lastPathComponent, kind: "This image can't be shown", symbol: "photo.badge.exclamationmark", isMissing: true)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Reload(url: file.url, generation: generation)) {
            let loaded = await EmbedImageLoader.shared.image(at: file.url)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}

/// A file the card can't show in place: its icon, its name and what it is. A double-click opens it.
struct CanvasFileChip: View {
    let name: String
    let kind: String
    let symbol: String
    var isMissing = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 32))
                .foregroundStyle(isMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
            Text(kind)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(isMissing ? "\(name): \(kind.lowercased())" : "Double-click to open “\(name)”")
    }
}
