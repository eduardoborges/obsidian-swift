import Foundation
import Testing
@testable import VaultKit

/// Auto pair brackets and Markdown syntax, one typed character at a time.
@Suite struct AutoPairTests {
    static let on = EditingRules.Pairing(brackets: true, markdown: true)

    /// Types `keys` from an empty note, the way the editor does: a rule's change when there is one, the character
    /// at the caret otherwise. Returns the text with `|` at the caret.
    func type(_ keys: String, pairing: EditingRules.Pairing = on, into start: String = "|") -> String {
        var (text, selection) = MarkdownFormattingTests.unmark(start)
        for key in keys {
            if let change = EditingRules.typing(String(key), in: text, selection: selection, pairing: pairing) {
                text = TextEdit.applying(change.edits, to: text)
                selection = change.selection
            } else {
                text = (text as NSString).replacingCharacters(in: selection, with: String(key))
                selection = NSRange(location: selection.location + (String(key) as NSString).length, length: 0)
            }
        }
        return MarkdownFormattingTests.mark(text, selection)
    }

    /// Typing the closers out of habit gives the same text as typing with pairing off.
    @Test(arguments: [
        "**bold** e *it* e __b__ e _i_",
        "`code` e ```",
        "[[Note]] e [[Note|alias]]",
        "- [ ] tarefa",
        "* item",
        "don't, it's",
        "snake_case e __init__",
        "a = b, x == y, ~5 min, a ~~b~~",
        "f(x) e (a (b)) e {c} e [d](e)",
        "\"aspas\" e 'simples'",
        "2 * 3 * 4",
        "un**believ**able e 2**3",
    ])
    func typingClosersByHabitGivesTheSameText(keys: String) {
        #expect(type(keys) == type(keys, pairing: .off))
    }

    @Test func openersTypeTheirClosers() {
        #expect(type("(") == "(|)")
        #expect(type("[[") == "[[|]]")
        #expect(type("**") == "**|**")
        #expect(type("`") == "`|`")
        #expect(type("\"") == "\"|\"")
        // Not in front of a word.
        #expect(type("(", into: "|palavra") == "(|palavra")
        #expect(type("*", into: "|palavra") == "*|palavra")
    }

    @Test func respectsEachSetting() {
        #expect(type("(", pairing: .init(brackets: false, markdown: true)) == "(|")
        #expect(type("*", pairing: .init(brackets: true, markdown: false)) == "*|")
        #expect(type("*", pairing: .init(brackets: false, markdown: true)) == "*|*")
    }

    @Test func aThirdBacktickStartsAFence() {
        #expect(type("```") == "```|")
    }

    @Test func aSpaceInAnEmptyEmphasisPairDropsTheCloser() {
        #expect(type("* ") == "* |")
        #expect(type("_ ") == "_ |")
        #expect(type("` ") == "` |`")
    }

    @Test(arguments: [
        ("*", "*⟦texto⟧*"), ("_", "_⟦texto⟧_"), ("~", "~⟦texto⟧~"), ("=", "=⟦texto⟧="), ("`", "`⟦texto⟧`"),
        ("(", "(⟦texto⟧)"), ("[", "[⟦texto⟧]"), ("{", "{⟦texto⟧}"), ("\"", "\"⟦texto⟧\""), ("'", "'⟦texto⟧'"),
    ])
    func wrapsASelectionAndKeepsItSelected(key: String, wrapped: String) {
        let (text, selection) = MarkdownFormattingTests.unmark("⟦texto⟧")
        let change = EditingRules.typing(key, in: text, selection: selection, pairing: Self.on)
        #expect(change.map { MarkdownFormattingTests.mark(TextEdit.applying($0.edits, to: text), $0.selection) } == wrapped)
    }

    @Test func wrappingTwiceMakesALinkOrBold() throws {
        var (text, selection) = MarkdownFormattingTests.unmark("Ver ⟦Roteiro do app⟧ hoje")
        for key in ["[", "["] {
            let change = try #require(EditingRules.typing(key, in: text, selection: selection, pairing: Self.on))
            text = TextEdit.applying(change.edits, to: text)
            selection = change.selection
        }
        #expect(MarkdownFormattingTests.mark(text, selection) == "Ver [[⟦Roteiro do app⟧]] hoje")
    }

    @Test func leavesOtherKeysAndSettingsAlone() {
        #expect(EditingRules.typing("x", in: "abc", selection: NSRange(location: 0, length: 3), pairing: Self.on) == nil)
        #expect(EditingRules.typing("[", in: "abc", selection: NSRange(location: 0, length: 3), pairing: .off) == nil)
        #expect(EditingRules.typing("~", in: "", selection: NSRange(location: 0, length: 0), pairing: Self.on) == nil)
        #expect(EditingRules.typing("ab", in: "", selection: NSRange(location: 0, length: 0), pairing: Self.on) == nil)
    }

    @Test func backspaceInAnEmptyPairDeletesBoth() {
        let delete = { (marked: String) -> String? in
            let (text, selection) = MarkdownFormattingTests.unmark(marked)
            return EditingRules.deletePair(in: text, at: selection.location, pairing: Self.on)
                .map { MarkdownFormattingTests.mark(TextEdit.applying($0.edits, to: text), $0.selection) }
        }
        #expect(delete("(|)") == "|")
        #expect(delete("[[|]]") == "[|]")
        #expect(delete("**|**") == "*|*")
        #expect(delete("a\"|\"") == "a|")
        #expect(delete("(a|)") == nil)
        #expect(delete("~|~") == nil)
        #expect(EditingRules.deletePair(in: "(|)", at: 1, pairing: .off) == nil)
    }
}
