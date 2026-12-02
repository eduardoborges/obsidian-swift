import SwiftUI
import VaultKit

extension EnvironmentValues {
    /// The notes the blocks around show inside, outermost first. Nil for a note's own blocks, where the note the
    /// context reads from starts the chain.
    @Entry var embedChain: EmbedChain?
    /// The find bar's matches in the note embed around, when it has any.
    @Entry var embedFind: EmbedFind?
}

/// What an embedded note shows with the find bar's matches marked, as `ReadingFind.mark` found them.
struct EmbedFind: Equatable {
    let title: [FindRange]
    let blocks: [Block]

    init?(_ block: Block) {
        guard case .foundInEmbed(_, let title, let blocks) = block else { return nil }
        self.title = title
        self.blocks = blocks
    }
}

/// `![[Note]]`, `![[Note#Heading]]` or `![[Note#^id]]`: the part of the note the embed names, as reading view shows
/// it, in a bordered box under a header that opens the note there. It shows the note as saved and shows it again
/// when the file changes. Embeds inside it show too, until one would show a note that's already around it or go
/// deeper than `EmbedChain.maxDepth`, and those say so instead.
struct NoteEmbedView: View {
    let request: EmbedRequest

    var body: some View {
        // Another embed in the same place, as after an edit to the note, reads its own note.
        NoteEmbedContent(request: request)
            .id([request.file.path, request.subpath ?? ""])
    }

    /// `Note`, or `Note › Plan › Week 1` for a heading. A block's id means nothing to read, so it's left out.
    static func title(of file: VaultItem, subpath: LinkSubpath?) -> String {
        guard case .headings = subpath, let subpath else { return file.name }
        return "\(file.name) › \(subpath.displayText)"
    }
}

private struct NoteEmbedContent: View {
    let request: EmbedRequest
    @Environment(\.embedChain) private var chain
    @Environment(\.typography) private var typography
    @Environment(\.embedFind) private var found
    @State private var model = NoteEmbedModel()

    private struct Reload: Hashable {
        let url: URL
        let subpath: LinkSubpath?
        let strictLineBreaks: Bool
        let generation: Int
    }

    var body: some View {
        let step = (chain ?? EmbedChain(root: request.context.notePath)).entering(request.file.path, subpath: subpath)
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content(step)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        // A quote or a done task around the box would grey out or strike through the note in it. With a style
        // set here, the header's buttons need their own colors.
        .foregroundStyle(Color.primary)
        .strikethrough(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Embedded note \(title)")
        .task(id: Reload(url: request.file.url, subpath: subpath, strictLineBreaks: strictLineBreaks, generation: vault?.indexGeneration ?? 0)) {
            #if DEBUG
            EditorDriver.track(model)
            #endif
            model.describe(title: title, step: step)
            guard case .show = step else { return }
            await model.load(request.file.url, subpath: subpath, strictLineBreaks: strictLineBreaks)
        }
    }

    private var vault: VaultModel? { request.context.vault }
    private var strictLineBreaks: Bool { vault?.config.strictLineBreaks ?? false }
    private var subpath: LinkSubpath? { request.subpath.flatMap { LinkSubpath($0) } }

    private var title: String {
        NoteEmbedView.title(of: request.file, subpath: subpath)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: EmbedKind.note.symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Button(action: request.open) {
                Text(AttributedString(title), marking: found?.title ?? [])
                    .findRings(found?.title.isEmpty == false)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Color(nsColor: .linkColor))
            }
            .buttonStyle(.link)
            .help("Open “\(title)”")
            Spacer(minLength: 8)
            Button(action: request.open) {
                Image(systemName: "arrow.up.forward.square")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Open “\(request.file.name)”")
            .accessibilityLabel("Open \(request.file.name)")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // Reading view makes its text selectable, which would take the click on the note's name.
        .textSelection(.disabled)
        .contextMenu { EmbedFileMenu(request: request) }
    }

    @ViewBuilder
    private func content(_ step: EmbedChain.Step) -> some View {
        switch step {
        case .loop:
            message("“\(request.file.name)” already shows around this embed, so it isn't shown again.", symbol: "arrow.triangle.2.circlepath")
        case .tooDeep:
            message("Embeds nested more than \(EmbedChain.maxDepth) deep don't show.", symbol: "square.stack.3d.down.right")
        case .show(let chain):
            if let blocks = shownBlocks, !blocks.isEmpty {
                BlockStack(blocks: blocks, context: context)
                    .font(.system(size: typography.bodySize))
                    .environment(\.embedChain, chain)
                    .environment(\.openURL, OpenURLAction { url in
                        guard let vault, let link = NoteLink(url: url) else { return .systemAction }
                        // Links inside resolve from the note they're written in, as in Obsidian.
                        vault.follow(link, from: request.file.path)
                        return .handled
                    })
                    .padding(12)
            } else {
                switch model.phase {
                case .loading:
                    // Reading a note takes a moment. A spinner would only flash.
                    Color.clear.frame(height: 12)
                case .shown:
                    message("This note is empty.", symbol: nil)
                case .missing:
                    message(missingText, symbol: "exclamationmark.triangle")
                case .failed(let reason):
                    message("Couldn't read the note. \(reason)", symbol: "exclamationmark.triangle")
                }
            }
        }
    }

    /// The blocks to show, with the find bar's matches when they have any. The find bar reads the note itself, so its
    /// blocks can show before this embed has read it.
    private var shownBlocks: [Block]? {
        switch model.phase {
        case .loading: found?.blocks
        case .shown(let blocks): found?.blocks ?? blocks
        case .missing, .failed: nil
        }
    }

    /// The blocks of the embedded note, whose links and embeds resolve from it. Its tasks only show, since a click
    /// would change a note other than the open one. The editor keeps a widget, and the request in it, while files
    /// come and go, so the vault's resolver comes first.
    private var context: BlockContext {
        BlockContext(resolver: vault?.resolver ?? request.context.resolver, notePath: request.file.path, vault: vault)
    }

    private var missingText: String {
        subpath.map { $0.missingMessage + "." } ?? "This note is empty."
    }

    private func message(_ text: String, symbol: String?) -> some View {
        Label {
            Text(text)
        } icon: {
            if let symbol { Image(systemName: symbol) }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension LinkSubpath {
    /// What an embed or a canvas card says when the note has no such heading or block.
    var missingMessage: String {
        switch self {
        case .block: "There's no block “\(displayText)” in this note"
        case .headings: "There's no heading “\(displayText)” in this note"
        }
    }
}

/// What an embedded note shows, read off the main thread. It's an object so the debug driver can list the embeds on
/// screen.
@Observable
final class NoteEmbedModel {
    nonisolated enum Phase: Equatable, Sendable {
        case loading
        case shown([Block])
        /// The note has no such heading or block.
        case missing
        case failed(String)
    }

    private(set) var phase = Phase.loading
    /// The header's text and how the chain ended, for the debug driver.
    private(set) var title = ""
    private(set) var step: EmbedChain.Step?
    /// What was read last, so a change elsewhere in the vault doesn't read the note again.
    private var loaded: (stamp: FileStamp, subpath: LinkSubpath?, strictLineBreaks: Bool)?

    func describe(title: String, step: EmbedChain.Step) {
        self.title = title
        self.step = step
    }

    func load(_ url: URL, subpath: LinkSubpath?, strictLineBreaks: Bool) async {
        let stamp = FileStamp(url)
        if let stamp, let loaded, loaded.stamp == stamp, loaded.subpath == subpath, loaded.strictLineBreaks == strictLineBreaks,
           phase != .loading {
            return
        }
        let phase = await Task.detached { Self.read(url, subpath: subpath, strictLineBreaks: strictLineBreaks) }.value
        guard !Task.isCancelled else { return }
        loaded = stamp.map { ($0, subpath, strictLineBreaks) }
        if phase != self.phase {
            self.phase = phase
        }
    }

    nonisolated static func read(_ url: URL, subpath: LinkSubpath?, strictLineBreaks: Bool) -> Phase {
        do {
            let text = try NoteStore.load(url).text
            guard let section = NoteSections.section(subpath, in: text) else { return .missing }
            return .shown(ReadingModel.blocks(for: section.markdown, strictLineBreaks: strictLineBreaks))
        } catch NoteStoreError.notUTF8 {
            return .failed("The file isn't UTF-8 text.")
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
