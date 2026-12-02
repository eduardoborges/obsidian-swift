import AppKit
import VaultKit

/// The editors' fonts at a font size.
nonisolated extension Typography {
    var bodyFont: NSFont { .systemFont(ofSize: bodySize) }
    var codeFont: NSFont { .monospacedSystemFont(ofSize: codeSize, weight: .regular) }

    var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }
}

/// Fonts and colors for Markdown syntax, shared by the source and visual editors.
enum MarkdownStyles {

    /// `%%Comments%%` stay readable for editing, a step dimmer than the text around them.
    static let commentColor = NSColor.secondaryLabelColor

    /// A link to a note that doesn't exist yet.
    static let unresolvedLinkColor = translucent(.linkColor, alpha: 0.55, name: "unresolvedLinkColor")

    static let tagBackgroundColor = translucent(.systemPurple, alpha: 0.12, name: "tagBackgroundColor")

    /// `color` at `alpha` in whichever appearance draws it. `withAlphaComponent` on its own fixes a system color
    /// to the appearance current when it runs, which outside drawing is the system's, not the window's.
    /// Colors with the same name compare equal, so each needs its own.
    nonisolated static func translucent(_ color: NSColor, alpha: CGFloat, name: NSColor.Name) -> NSColor {
        NSColor(name: name) { appearance in
            var resolved = color
            appearance.performAsCurrentDrawingAppearance { resolved = color.withAlphaComponent(alpha) }
            return resolved
        }
    }

    /// Restyles `range`, the whole note by default, from scratch. The spans have to fall inside it.
    static func apply(_ spans: [SyntaxSpan], typography: Typography, to storage: NSTextStorage, in range: NSRange? = nil) {
        storage.setAttributes(typography.baseAttributes, range: range ?? NSRange(location: 0, length: storage.length))

        for span in spans {
            switch span.role {
            case .frontmatter:
                storage.addAttributes([
                    .font: typography.codeFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ], range: span.range)
            case .heading(let level):
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: typography.headingSize(level: level), weight: .bold), range: span.range)
            case .strong:
                addTrait(.boldFontMask, to: storage, in: span.range)
            case .emphasis:
                addTrait(.italicFontMask, to: storage, in: span.range)
            case .strikethrough:
                storage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ], range: span.range)
            case .code:
                storage.addAttributes([
                    .font: typography.codeFont,
                    .backgroundColor: NSColor.quaternarySystemFill,
                ], range: span.range)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.range)
            case .tag:
                storage.addAttributes([
                    .foregroundColor: NSColor.systemPurple,
                    .backgroundColor: tagBackgroundColor,
                ], range: span.range)
            case .quote:
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.range)
            case .marker:
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.range)
            case .comment:
                storage.addAttribute(.foregroundColor, value: commentColor, range: span.range)
            case .highlight(let color):
                storage.addAttribute(.backgroundColor, value: highlightColors[color] ?? .clear, range: span.range)
            case .footnote:
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: span.range)
            }
        }
    }

    /// A `==highlight==`'s background, by the color its emoji picks. Without one it's yellow, like Obsidian's default.
    static let highlightColors: [HighlightColor: NSColor] = Dictionary(uniqueKeysWithValues: HighlightColor.allCases.map { color in
        let base: NSColor = switch color {
        case .plain, .yellow: .systemYellow
        case .red: .systemRed
        case .orange: .systemOrange
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        }
        return (color, base.withAlphaComponent(0.3))
    })

    /// Every character in `range` has a font, which `apply` sets first.
    static func addTrait(_ trait: NSFontTraitMask, to storage: NSTextStorage, in range: NSRange) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            guard let font = value as? NSFont else { return }
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: subrange)
        }
    }
}
