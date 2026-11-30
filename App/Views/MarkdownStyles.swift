import AppKit
import VaultKit

/// Fonts and colors for Markdown syntax, shared by the source and visual editors.
enum MarkdownStyles {
    static let baseFont = NSFont.systemFont(ofSize: Typography.bodySize)

    static let baseAttributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Typography.lineSpacing
        return [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }()

    static let codeFont = NSFont.monospacedSystemFont(ofSize: Typography.codeSize, weight: .regular)

    /// `%%Comments%%` stay readable for editing, a step dimmer than the text around them.
    static let commentColor = NSColor.secondaryLabelColor

    /// Restyles `range`, the whole note by default, from scratch. The spans have to fall inside it.
    static func apply(_ spans: [SyntaxSpan], to storage: NSTextStorage, in range: NSRange? = nil) {
        storage.setAttributes(baseAttributes, range: range ?? NSRange(location: 0, length: storage.length))

        for span in spans {
            switch span.role {
            case .frontmatter:
                storage.addAttributes([
                    .font: codeFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ], range: span.range)
            case .heading(let level):
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: Typography.headingSize(level: level), weight: .bold), range: span.range)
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
                    .font: codeFont,
                    .backgroundColor: NSColor.quaternarySystemFill,
                ], range: span.range)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.range)
            case .tag:
                storage.addAttributes([
                    .foregroundColor: NSColor.systemPurple,
                    .backgroundColor: NSColor.systemPurple.withAlphaComponent(0.12),
                ], range: span.range)
            case .quote:
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.range)
            case .marker:
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.range)
            case .comment:
                storage.addAttribute(.foregroundColor, value: commentColor, range: span.range)
            }
        }
    }

    static func addTrait(_ trait: NSFontTraitMask, to storage: NSTextStorage, in range: NSRange) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? NSFont ?? baseFont
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: subrange)
        }
    }
}
