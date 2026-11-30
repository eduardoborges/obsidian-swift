import Foundation
import VaultKit

extension BlockContext {
    /// The vault file an embed shows. `nil` for a web image and for a file that isn't there.
    func file(for embed: Embed) -> VaultItem? {
        resolver.resolve(embed, from: notePath)
    }

    /// Where a click on an embed's text goes. A file it shows opens by its vault path, since a Markdown path
    /// that only resolved by its file name or through `../` wouldn't resolve again as a plain link.
    func linkURL(for embed: Embed) -> URL? {
        if let file = file(for: embed) {
            // A PDF's `#page=` opens it at that page too.
            let heading = file.kind == .note || EmbedKind(file: file) == .pdf ? embed.subpath : nil
            return NoteLink.wiki(WikiLink(target: file.path, heading: heading)).url
        }
        switch embed.source {
        case .wiki(let link): return NoteLink.wiki(link).url
        case .markdown(let destination, _): return NoteLink.url(forMarkdownDestination: destination)
        }
    }
}
