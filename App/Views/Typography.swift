import CoreGraphics

/// Sizes shared by the editor and reading view, so switching modes doesn't make the text jump.
nonisolated enum Typography {
    static let bodySize: CGFloat = 15
    static let codeSize: CGFloat = 13.5
    static let lineSpacing: CGFloat = 4
    /// Obsidian's "readable line length".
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

    static func headingSize(level: Int) -> CGFloat {
        switch level {
        case 1: 28
        case 2: 23
        case 3: 19
        case 4: 17
        default: 15
        }
    }
}
