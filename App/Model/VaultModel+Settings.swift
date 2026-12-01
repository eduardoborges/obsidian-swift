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

extension VaultModel {
    /// Settings › Default file to open. An `autorun` left by an older Obsidian comes out of the Daily notes settings
    /// first, as Obsidian 1.15 takes it out while the plugin is on, so it can't stand in for an empty choice.
    func changeOpeningBehavior(to setting: String) {
        guard let root else { return }
        if config.dailyNotes.autorun, config.corePlugins.isEnabled(CorePlugins.dailyNotes) {
            do {
                try DailyNoteSettings.removeAutorun(inVault: root)
            } catch {
                settingsError = "Couldn't change the vault's settings: \(error.localizedDescription)"
                return
            }
        }
        changeSettings { $0.openBehavior = setting }
    }
}
