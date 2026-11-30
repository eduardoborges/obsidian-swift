import Foundation
import VaultKit

extension VaultModel {
    /// Changes the open vault's `app.json` the way Obsidian's Settings window does: the file is read again, only
    /// the keys `change` sets are written, and the rest stays as Obsidian left it. Then the app reads the
    /// settings again. `change` should set one setting, so it can't put back a value read before.
    func changeSettings(_ change: (inout AppSettings) -> Void) {
        guard let root else { return }
        do {
            try AppSettings.update(inVault: root, change)
        } catch {
            settingsError = "Couldn't change the vault's settings: \(error.localizedDescription)"
        }
        reloadConfig()
    }
}
