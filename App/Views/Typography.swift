import CoreGraphics

/// Sizes shared by the editor and reading view, so switching modes doesn't make the text jump.
nonisolated enum Typography {
    static let bodySize: CGFloat = 15
    static let codeSize: CGFloat = 13.5
    static let lineSpacing: CGFloat = 4
    /// Obsidian's "readable line length".
    static let readableWidth: CGFloat = 720
    static let horizontalMargin: CGFloat = 40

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
