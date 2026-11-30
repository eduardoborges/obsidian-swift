import SwiftUI
import VaultKit

/// What an embed view gets: the file, the link that embeds it and the note around it.
struct EmbedRequest {
    let embed: Embed
    let file: VaultItem
    let context: BlockContext

    var kind: EmbedKind { EmbedKind(file: file) }

    /// The heading, `^block` or PDF fragment after `#`.
    var subpath: String? { embed.subpath }

    /// The heading or block a note embed shows, as `Plan › Week 1` or `^summary`. Nil for the whole note, and for
    /// other kinds of file, whose fragment, like a PDF's `#page=3`, doesn't name a part of the file to list.
    var notePart: String? {
        guard kind == .note else { return nil }
        return subpath.flatMap(LinkSubpath.init)?.displayText
    }

    /// The file's name, and the heading or block when the embed shows one.
    var title: String {
        notePart.map { "\(file.url.lastPathComponent) › \($0)" } ?? file.url.lastPathComponent
    }

    func open() {
        context.vault?.openEmbedded(file, subpath: subpath)
    }

    func openInDefaultApp() {
        NSWorkspace.shared.open(file.url)
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}

/// The view each kind of file embeds as. A package that renders a kind adds its line here, as in
/// `.pdf: { AnyView(PDFEmbedView(request: $0)) }`. A kind left out shows a card (notes) or a file chip (the
/// rest).
enum EmbedViews {
    static let registered: [EmbedKind: (EmbedRequest) -> AnyView] = [
        .image: { AnyView(EmbedImageView(request: $0)) },
        .base: { AnyView(BaseEmbedView.view(for: $0)) },
        .pdf: { AnyView(PDFEmbedView(request: $0)) },
        .video: { AnyView(MediaEmbedView(request: $0)) },
        .audio: { AnyView(MediaEmbedView(request: $0)) },
        .canvas: { AnyView(CanvasEmbedView(request: $0)) },
        .note: { AnyView(NoteEmbedView(request: $0)) },
    ]
}

/// Shows an embed on its own line in reading view, by the kind of file it resolves to.
struct EmbedRouter: View {
    let embed: Embed
    let context: BlockContext
    @Environment(\.rendersStill) private var rendersStill

    var body: some View {
        if rendersStill {
            EmbedStillChip(embed: embed)
        } else if let url = embed.remoteURL {
            EmbedImageView(webImage: url, embed: embed, context: context)
        } else if let file = context.file(for: embed) {
            let request = EmbedRequest(embed: embed, file: file, context: context)
            if let view = EmbedViews.registered[request.kind] {
                view(request)
            } else {
                switch request.kind {
                case .note, .base, .canvas: EmbedCard(request: request)
                default: EmbedFileChip(request: request)
                }
            }
        } else {
            InlineText(runs: [InlineRun(text: embed.displayText, kind: .embed(embed))], context: context)
        }
    }
}

extension VaultModel {
    /// Opens a file an embed shows, scrolled to the heading or block it names when it's a note, or on the view it
    /// names when it's a base.
    func openEmbedded(_ file: VaultItem, subpath: String?) {
        if file.kind == .base {
            open(file, onView: subpath)
        } else {
            open(file, at: subpath.flatMap(LinkSubpath.init))
        }
    }
}
