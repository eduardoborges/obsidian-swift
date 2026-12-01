import AppKit
import Highlighter
import SwiftUI
import VaultKit

/// Colors code by its language with HighlighterSwift, which runs highlight.js from the app's bundle, so it works
/// offline. Each token gets one color that follows the appearance: GitHub's light theme, or its dark one.
final class CodeHighlighter {
    static let shared = CodeHighlighter()

    struct Token: Equatable {
        /// In UTF-16 units of the code.
        let range: NSRange
        let color: NSColor
    }

    private struct Key: Hashable {
        let language: String
        let code: String
    }

    private struct Themes {
        let highlighter: Highlighter
        let light: Theme
        let dark: Theme
        /// What each theme gives text outside every token, which keeps the app's own text color instead.
        let lightText: NSColor?
        let darkText: NSColor?
    }

    /// Made on first use, since loading highlight.js takes a moment.
    private lazy var themes: Themes? = {
        guard let highlighter = Highlighter(), highlighter.setTheme("github"), let light = highlighter.theme,
              highlighter.setTheme("github-dark"), let dark = highlighter.theme else { return nil }
        func plainColor(in theme: Theme) -> NSColor? {
            highlighter.theme = theme
            return highlighter.highlight("x", as: "plaintext")?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        }
        return Themes(highlighter: highlighter, light: light, dark: dark, lightText: plainColor(in: light), darkText: plainColor(in: dark))
    }()

    private var tokens: [Key: [Token]] = [:]
    /// One color per pair of theme colors, so the same token compares equal from one restyle to the next.
    private var colors: [String: NSColor] = [:]

    /// The colored tokens of `code`, or `nil` when the language, from a code block's info string, isn't one
    /// highlight.js knows.
    func tokens(for code: String, language: String?) -> [Token]? {
        // Every edit to a block colors it again on the main thread, two passes of about 3 ms per 1,000 characters,
        // so a very long block stays plain.
        guard let name = CodeLanguage.highlightName(info: language), !code.isEmpty, code.utf16.count <= 12_000 else { return nil }
        let key = Key(language: name, code: code)
        if let cached = tokens[key] {
            return cached.isEmpty ? nil : cached
        }
        let found = highlight(code, as: name) ?? []
        if tokens.count > 300 {
            tokens.removeAll()
        }
        tokens[key] = found
        return found.isEmpty ? nil : found
    }

    /// `code` with its tokens' colors, for reading view.
    func attributed(_ code: String, language: String?) -> AttributedString {
        var attributed = AttributedString(code)
        for token in tokens(for: code, language: language) ?? [] {
            if let range = Range(token.range, in: attributed) {
                attributed[range].foregroundColor = Color(nsColor: token.color)
            }
        }
        return attributed
    }

    private func highlight(_ code: String, as language: String) -> [Token]? {
        guard let themes else { return nil }
        themes.highlighter.theme = themes.light
        let light = themes.highlighter.highlight(code, as: language)
        themes.highlighter.theme = themes.dark
        let dark = themes.highlighter.highlight(code, as: language)
        // Both themes split the code the same way, and the text has to come back as it went in.
        guard let light, let dark, light.string == code, dark.string == code else { return nil }

        var boundaries: Set<Int> = [0, light.length]
        for string in [light, dark] {
            string.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: string.length)) { _, range, _ in
                boundaries.insert(range.location)
            }
        }
        let sorted = boundaries.sorted()
        var found: [Token] = []
        for (start, end) in zip(sorted, sorted.dropFirst()) where start < end {
            let lightColor = light.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor
            let darkColor = dark.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor
            guard let lightColor, let darkColor, lightColor != themes.lightText || darkColor != themes.darkText else { continue }
            let color = color(light: lightColor, dark: darkColor)
            if let last = found.last, last.color == color, NSMaxRange(last.range) == start {
                found[found.count - 1] = Token(range: NSRange(location: last.range.location, length: end - last.range.location), color: color)
            } else {
                found.append(Token(range: NSRange(location: start, length: end - start), color: color))
            }
        }
        return found
    }

    private func color(light: NSColor, dark: NSColor) -> NSColor {
        let key = "\(light.hexDescription)|\(dark.hexDescription)"
        if let color = colors[key] { return color }
        let color = Self.dynamicColor(light: light, dark: dark)
        colors[key] = color
        return color
    }

    /// AppKit asks the color for its value wherever it draws, so the provider can't be tied to the main actor.
    nonisolated private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

private extension NSColor {
    var hexDescription: String {
        guard let rgb = usingColorSpace(.sRGB) else { return description }
        return String(format: "%02X%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255),
                      Int(rgb.blueComponent * 255), Int(rgb.alphaComponent * 255))
    }
}
