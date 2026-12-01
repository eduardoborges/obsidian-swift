import Foundation
import VaultKit

extension VaultModel {
    /// The backlinks inspector shows only while a vault is open, but the choice is kept for the next one.
    var isShowingBacklinks: Bool {
        get { root != nil && showsBacklinks }
        set { showsBacklinks = newValue }
    }

    /// Opens the note or canvas that holds `mention`, at the mention.
    func reveal(_ source: VaultItem, at mention: Mention) {
        reveal(source, selecting: mention.range, line: mention.line, inCard: mention.card)
    }

    /// Turns a plain mention of `note` in `source` into a link and saves `source`. The file is read again
    /// first, and nothing is written if the mention moved or the file changes before the save.
    /// Returns whether it saved.
    @discardableResult
    func link(_ mention: Mention, in source: VaultItem, to note: VaultItem) -> Bool {
        do {
            let snapshot = try NoteStore.load(source.url)
            let text = try mention.linking(to: note, in: snapshot.text, resolver: resolver)
            _ = try NoteStore.save(text, to: source.url, replacing: snapshot)
            didWriteFile()
            return true
        } catch LinkingError.textChanged {
            errorMessage = "“\(source.name)” changed since the mention was found, so the link wasn't added. The list now shows the note as it is."
            didWriteFile()
        } catch LinkingError.unlinkableName {
            errorMessage = "“\(mention.text)” can't become a link to “\(note.name)”, because a wikilink can't hold [, ], |, # or ^."
        } catch LinkingError.wouldEmbed {
            errorMessage = "“\(mention.text)” comes right after a “!”, so a link there would embed “\(note.name)” instead."
        } catch NoteStoreError.changedOnDisk {
            errorMessage = "“\(source.name)” changed on disk while saving, so the link wasn't added."
            didWriteFile()
        } catch NoteStoreError.notUTF8 {
            errorMessage = "“\(source.name)” isn't UTF-8 text, so it can't be edited."
        } catch {
            errorMessage = "Couldn't save “\(source.name)”: \(error.localizedDescription)"
        }
        return false
    }
}
