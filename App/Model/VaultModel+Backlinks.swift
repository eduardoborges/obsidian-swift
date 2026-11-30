import Foundation
import VaultKit

extension VaultModel {
    /// Turns a plain mention of `note` in `source` into a link and saves `source`. The file is read again
    /// first, and nothing is written if the mention moved or the file changes before the save.
    func link(_ mention: Mention, in source: VaultItem, to note: VaultItem) {
        do {
            let snapshot = try NoteStore.load(source.url)
            guard let text = mention.linking(to: note, in: snapshot.text, resolver: resolver) else {
                errorMessage = "“\(source.name)” changed since the mention was found, so the link wasn't added. The list now shows the note as it is."
                didWriteFile()
                return
            }
            _ = try NoteStore.save(text, to: source.url, replacing: snapshot)
            didWriteFile()
        } catch NoteStoreError.changedOnDisk {
            errorMessage = "“\(source.name)” changed on disk while saving, so the link wasn't added."
            didWriteFile()
        } catch NoteStoreError.notUTF8 {
            errorMessage = "“\(source.name)” isn't UTF-8 text, so it can't be edited."
        } catch {
            errorMessage = "Couldn't save “\(source.name)”: \(error.localizedDescription)"
        }
    }
}
