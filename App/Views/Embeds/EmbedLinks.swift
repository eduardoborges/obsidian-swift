import Foundation
import VaultKit

extension BlockContext {
    /// The vault file an embed shows. `nil` for a web image and for a file that isn't there.
    func file(for embed: Embed) -> VaultItem? {
        resolver.resolve(embed, from: notePath)
    }
}

extension Embed {
    /// Where a click on the embed's text goes: the same place its link would.
    var linkURL: URL? {
        switch source {
        case .wiki(let link): NoteLink.wiki(link).url
        case .markdown(let destination, _): NoteLink.url(forMarkdownDestination: destination)
        }
    }
}
