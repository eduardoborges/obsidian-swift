import Foundation

/// The language of a fenced code block, by the name highlight.js gives it.
public enum CodeLanguage {
    /// The name to highlight a block as, from its info string: its first word, lowercased. Most of the names Obsidian
    /// takes are highlight.js aliases too. `nil` for plain text, which gets no colors.
    public static func highlightName(info: String?) -> String? {
        guard let word = info?.split(whereSeparator: \.isWhitespace).first?.lowercased(), !word.isEmpty else { return nil }
        if plainText.contains(word) { return nil }
        return renamed[word] ?? word
    }

    private static let plainText: Set<String> = ["text", "txt", "plain", "plaintext"]

    /// Names that Obsidian's highlighter, Prism, or a common plugin reads differently from highlight.js.
    private static let renamed: [String: String] = [
        // highlight.js's "shell" is a terminal session, with prompts; Prism's is a script.
        "shell": "bash",
        "dataviewjs": "javascript",
        "js-engine": "javascript",
        "svelte": "xml",
        "vue": "xml",
    ]
}
