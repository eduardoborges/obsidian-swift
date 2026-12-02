import CoreGraphics
import SwiftUI
import VaultKit

/// Sizes shared by the editor and reading view, so switching modes doesn't make the text jump. They follow the size
/// of the body text.
nonisolated struct Typography: Equatable, Sendable {
    /// Appearance › Font size, in points, zoomed in a note by View › Zoom In and Zoom Out.
    let bodySize: CGFloat

    init(fontSize: Double = FontSize.standard) {
        bodySize = CGFloat(fontSize)
    }

    /// `size` scaled to this font size. The sizes below were picked for 15-point text.
    func scaled(_ size: CGFloat) -> CGFloat {
        size * bodySize / 15
    }

    var codeSize: CGFloat { scaled(13.5) }
    var lineSpacing: CGFloat { scaled(4) }

    func headingSize(level: Int) -> CGFloat {
        switch level {
        case 1: scaled(28)
        case 2: scaled(23)
        case 3: scaled(19)
        case 4: scaled(17)
        default: bodySize
        }
    }

    // MARK: Line width

    /// Obsidian's "readable line length". Like Obsidian's, it doesn't change with the font size.
    static let readableWidth: CGFloat = 720
    static let horizontalMargin: CGFloat = 40

    /// The widest a line of text gets: `readableWidth` with Readable line length on, the window's width with it off.
    static func lineWidth(readable: Bool) -> CGFloat {
        readable ? readableWidth : .infinity
    }

    /// The inset on each side of an editor `width` wide that keeps its lines `lineWidth(readable:)` at most.
    static func sideInset(forWidth width: CGFloat, readable: Bool) -> CGFloat {
        readable ? max(horizontalMargin, (width - readableWidth) / 2) : horizontalMargin
    }
}

extension EnvironmentValues {
    /// The open vault's font size. Views hosted outside the window's SwiftUI tree, like the editor's widgets, get it
    /// from the editor.
    @Entry var typography = Typography()
}
