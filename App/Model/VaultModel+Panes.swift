import Foundation
import VaultKit

extension VaultModel {
    /// Opens the inspector on `pane`.
    func show(_ pane: InspectorPane) {
        inspectorPane = pane
        isShowingBacklinks = true
    }

    /// Fills the sidebar's search field with Obsidian's search for `tag`, which finds the tags nested under it too.
    func search(tag: String) {
        searchRequest = "tag:#" + tag
    }
}
