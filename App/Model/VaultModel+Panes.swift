import AppKit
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

    // MARK: Outline

    /// Scrolls the open note to `heading`, in the editor or reading view. It stays out of the history, like a scroll.
    func show(_ heading: OutlineHeading, takingFocus: Bool) {
        guard let note = openNote else { return }
        pendingAnchor = NoteAnchor(path: note.item.path, subpath: heading.subpath, line: heading.line, takesFocus: takingFocus)
        // The editor takes the keyboard with the anchor. Reading view takes it as it does after the quick switcher.
        if takingFocus, mode == .reading {
            pendingFocus = note.item.path
        }
    }

    /// Moves the section of `outline.headings[index]` before the heading at `destination`, or to the end of the note,
    /// as one step for Edit › Undo. Beeps and returns nil when the outline is older than the note's text or nothing
    /// would move.
    @discardableResult
    func moveSection(_ index: Int, before destination: Int, in outline: OutlineSnapshot, undoManager: UndoManager?) -> SectionMove? {
        guard let note = openNote, note.text == outline.text,
              let move = NoteOutline.moveSection(index, before: destination, in: outline.headings, text: outline.text) else {
            NSSound.beep()
            return nil
        }
        note.edit(move.edits, actionName: "Move Section", undoManager: undoManager)
        return move
    }
}

extension VaultModel {
    // MARK: Outgoing links

    /// The notes whose names and aliases the Outgoing links pane looks for, leaving out Excluded files, as Obsidian does.
    func unlinkedMentionCandidates() async -> [UnlinkedMentions.Candidate] {
        let aliases = await index.aliases
        return tree.allFiles
            .filter { $0.kind == .note && !config.isExcluded($0.path) }
            .map { UnlinkedMentions.Candidate(note: $0, aliases: aliases[$0.path] ?? []) }
    }

    /// Turns a plain mention of `target` in the open `note` into a link, as one step for Edit › Undo. Beeps when the
    /// note changed since the mention was found.
    func link(_ mention: Mention, in note: NoteSession, to target: VaultItem, undoManager: UndoManager?) {
        do throws(LinkingError) {
            let edit = try mention.linkingEdit(to: target, in: note.text, resolver: resolver)
            note.edit([edit], actionName: "Link Mention", undoManager: undoManager)
        } catch {
            switch error {
            case .textChanged:
                NSSound.beep()
            case .unlinkableName:
                errorMessage = "“\(mention.text)” can't become a link to “\(target.name)”, because a wikilink can't hold [, ], |, # or ^."
            case .wouldEmbed:
                errorMessage = "“\(mention.text)” comes right after a “!”, so a link there would embed “\(target.name)” instead."
            }
        }
    }
}

/// A note's headings and the text they were found in.
struct OutlineSnapshot: Equatable {
    var text = ""
    var headings: [OutlineHeading] = []
}
