import SwiftUI
import VaultKit

/// The note a link previews, and where in it.
struct PagePreviewTarget: Equatable {
    let item: VaultItem
    let subpath: LinkSubpath?

    /// Nil for a link that previews nothing: one to a file that isn't a note, to no file, a tag or a web address.
    init?(_ link: NoteLink, from sourcePath: String, resolver: LinkResolver) {
        let file: VaultItem?
        switch link {
        case .wiki(let wikiLink):
            file = resolver.resolve(wikiLink, from: sourcePath)
            subpath = wikiLink.subpath
        case .path(let destination):
            guard let markdown = MarkdownLinkDestination(destination) else { return nil }
            file = resolver.resolve(markdownPath: destination, from: sourcePath)
            subpath = markdown.subpath
        case .uri, .tag:
            return nil
        }
        guard let file, file.kind == .note else { return nil }
        item = file
    }
}

extension EnvironmentValues {
    /// On in reading view, where resting the pointer on a link previews its note. Off elsewhere: the editor's
    /// widgets wait for ⌘ like the rest of the editor, and a preview's own links don't open another one.
    @Entry var showsPagePreviews = false
}

extension VaultModel {
    /// Obsidian's Page preview core plugin, on unless the vault turns it off.
    var showsPagePreviews: Bool {
        config.corePlugins.isEnabled(CorePlugins.pagePreview)
    }
}

/// A link's page preview: the note in reading view, scrolled to the heading or block the link names, as tall as
/// it needs up to `maxHeight`. A click on the text opens the note, and a link in it follows from the note.
struct PagePreviewView: View {
    let target: PagePreviewTarget
    let vault: VaultModel
    let onOpen: () -> Void
    let onFollow: (NoteLink) -> Void
    var onPointerInside: (Bool) -> Void = { _ in }
    @State private var loaded: Loaded?
    @State private var failed = false
    @State private var contentHeight: CGFloat = 0

    static let width: CGFloat = 440
    static let maxHeight: CGFloat = 380

    private struct Loaded {
        let blocks: [Block]
        let anchor: PreviewAnchor?
    }

    var body: some View {
        Group {
            if let loaded {
                PreviewDocument(
                    title: target.item.name, blocks: loaded.blocks, anchor: loaded.anchor,
                    context: BlockContext(resolver: vault.resolver, notePath: target.item.path, vault: vault),
                    contentHeight: $contentHeight, onOpen: onOpen, onFollow: onFollow
                )
            } else if failed {
                ContentUnavailableView("Can't Read This Note", systemImage: "doc.badge.ellipsis")
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: Self.width, height: loaded == nil ? 100 : min(max(contentHeight, 60), Self.maxHeight))
        .environment(\.showsPagePreviews, false)
        // The previewed note's lines aren't those of the note in reading view behind it.
        .environment(\.readingFolds, nil)
        .onHover(perform: onPointerInside)
        .task(id: target) {
            await load()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of “\(target.item.name)”")
    }

    /// The open note's text as it is on screen, unsaved edits and all, or else the index's copy or the file's.
    private func load() async {
        let text: String?
        if let note = vault.openNote, note.item.path == target.item.path {
            text = note.text
        } else if let entry = await vault.index.entry(atPath: target.item.path), entry.metadata != nil {
            text = entry.text
        } else {
            let url = target.item.url
            text = await Task.detached { try? NoteStore.load(url).text }.value
        }
        guard let text else {
            failed = true
            return
        }
        let blocks = ReadingModel.blocks(for: text, strictLineBreaks: vault.config.strictLineBreaks)
        loaded = Loaded(blocks: blocks, anchor: target.subpath.flatMap { PreviewAnchor($0, in: text) })
    }
}

/// Where a preview scrolls to, by the ids reading view gives headings and blocks: the top-level block that holds
/// the heading or block, found the way reading view finds a link's anchor.
private enum PreviewAnchor: Hashable {
    case heading(HeadingID)
    case block(BlockID)

    init?(_ subpath: LinkSubpath, in text: String) {
        if let index = AnchorLocator.readingBlockIndex(of: subpath, in: text) {
            self = .block(BlockID(index: index))
        } else if case .headings(let path) = subpath, let heading = path.last {
            // A heading the locator can't match still counts when reading view shows one with the same text.
            self = .heading(HeadingID(heading))
        } else {
            return nil
        }
    }
}

private struct PreviewDocument: View {
    let title: String
    let blocks: [Block]
    let anchor: PreviewAnchor?
    let context: BlockContext
    @Binding var contentHeight: CGFloat
    let onOpen: () -> Void
    let onFollow: (NoteLink) -> Void
    @Environment(\.typography) private var typography

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title)
                        .font(.title2.bold())
                    BlockStack(blocks: blocks, context: context, identifiesBlocks: true)
                }
                .font(.system(size: typography.bodySize))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .contentShape(.rect)
                // Links in the text take their own clicks first.
                .onTapGesture(perform: onOpen)
                .help("Click to open “\(title)”")
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                contentHeight = height
            }
            .task {
                switch anchor {
                case .heading(let id): proxy.scrollTo(id, anchor: .top)
                case .block(let id): proxy.scrollTo(id, anchor: .top)
                case nil: break
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let link = NoteLink(url: url) else { return .systemAction }
            onFollow(link)
            return .handled
        })
        .accessibilityAction(named: "Open Note", onOpen)
    }
}
