import Foundation
import VaultKit

extension VaultModel {
    /// Changes the open vault's `app.json` the way Obsidian's Settings window does: the file is read again, only
    /// the keys `change` sets are written, and the rest stays as Obsidian left it. Then the app reads the
    /// settings again. `change` should set one setting, so it can't put back a value read before.
    @discardableResult
    func changeSettings(_ change: (inout AppSettings) -> Void) -> Bool {
        guard let root else { return false }
        defer { reloadConfig() }
        do {
            try AppSettings.update(inVault: root, change)
            return true
        } catch {
            settingsError = "Couldn't change the vault's settings: \(error.localizedDescription)"
            return false
        }
    }
}

extension VaultModel {
    /// Settings › Default file to open. An `autorun` left by an older Obsidian then comes out of the Daily notes
    /// settings, as Obsidian 1.15 takes it out while the plugin is on, so it can't stand in for an empty choice. The
    /// choice is written first, as Obsidian's migration does, so a failed write leaves the vault as it was.
    func changeOpeningBehavior(to setting: String) {
        guard let root, changeSettings({ $0.openBehavior = setting }) else { return }
        guard config.dailyNotes.autorun, config.corePlugins.isEnabled(CorePlugins.dailyNotes) else { return }
        do {
            try DailyNoteSettings.removeAutorun(inVault: root)
        } catch {
            settingsError = "Couldn't change the vault's settings: \(error.localizedDescription)"
        }
        reloadConfig()
    }
}
