import Foundation
import VaultKit

extension VaultModel {
    /// The sizes of the open vault's text, at its font size.
    var typography: Typography {
        Typography(fontSize: fontSize)
    }

    /// The sizes of a note's text: the font size, zoomed by View › Zoom In and Zoom Out.
    var noteTypography: Typography {
        Typography(fontSize: fontSize * ZoomLevel.scale(zoomLevel))
    }

    /// Reads the font size and zoom level this Mac keeps for the vault, and keeps them from then on. Only a vault the
    /// user opened calls this, as with `restoreWorkspace`, so the window `Snapshot` sets up neither reads nor changes
    /// them.
    func restoreAppearance() {
        guard let root else { return }
        let fontSizes = FontSizeStore(vault: root)
        fontSize = fontSizes.load()
        fontSizeStore = fontSizes
        let zoomLevels = ZoomLevelStore(vault: root)
        zoomLevel = zoomLevels.load()
        zoomLevelStore = zoomLevels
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

    /// View › Increase Font Size, like Obsidian's command of that name, which has no shortcut.
    func increaseFontSize() {
        setFontSize(fontSize + FontSize.step)
    }

    /// View › Decrease Font Size, like Obsidian's.
    func decreaseFontSize() {
        setFontSize(fontSize - FontSize.step)
    }

    var canZoomIn: Bool {
        root != nil && zoomLevel < ZoomLevel.range.upperBound
    }

    var canZoomOut: Bool {
        root != nil && zoomLevel > ZoomLevel.range.lowerBound
    }

    var canResetZoom: Bool {
        root != nil && zoomLevel != ZoomLevel.standard
    }

    /// View › Zoom In on a note.
    func zoomIn() {
        setZoomLevel(zoomLevel + ZoomLevel.step)
    }

    /// View › Zoom Out on a note.
    func zoomOut() {
        setZoomLevel(zoomLevel - ZoomLevel.step)
    }

    /// View › Reset Zoom on a note, which leaves the font size alone.
    func resetZoom() {
        setZoomLevel(ZoomLevel.standard)
    }

    private func setZoomLevel(_ level: Double) {
        guard root != nil else { return }
        let clamped = ZoomLevel.clamped(level)
        if clamped != zoomLevel {
            zoomLevel = clamped
        }
    }
}
