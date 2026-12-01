import Foundation
import VaultKit

extension VaultModel {
    /// The sizes of the open vault's text, at its font size.
    var typography: Typography {
        Typography(fontSize: fontSize)
    }

    /// Reads the font size this Mac keeps for the vault and keeps it from then on. Only a vault the user opened calls
    /// this, as with `restoreWorkspace`, so the window `Snapshot` sets up neither reads nor changes it.
    func restoreFontSize() {
        guard let root else { return }
        let store = FontSizeStore(vault: root)
        fontSize = store.load()
        fontSizeStore = store
    }

    func setFontSize(_ size: Double) {
        guard root != nil else { return }
        let clamped = FontSize.clamped(size)
        if clamped != fontSize {
            fontSize = clamped
        }
    }

    var canIncreaseFontSize: Bool {
        root != nil && fontSize < FontSize.range.upperBound
    }

    var canDecreaseFontSize: Bool {
        root != nil && fontSize > FontSize.range.lowerBound
    }

    var canResetFontSize: Bool {
        root != nil && fontSize != FontSize.standard
    }

    /// View › Zoom In on a note, like Obsidian's Increase font size.
    func increaseFontSize() {
        setFontSize(fontSize + FontSize.step)
    }

    /// View › Zoom Out on a note, like Obsidian's Decrease font size.
    func decreaseFontSize() {
        setFontSize(fontSize - FontSize.step)
    }

    /// View › Reset Zoom on a note.
    func resetFontSize() {
        setFontSize(FontSize.standard)
    }
}
