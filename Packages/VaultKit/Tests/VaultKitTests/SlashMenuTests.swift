import Foundation
import Testing
@testable import VaultKit

/// Whether the last `/` in `text`, or the one right before its `‸`, opens the menu.
private func opens(_ text: String) -> Bool {
    let plain = text.replacingOccurrences(of: "‸", with: "")
    let slash = text.range(of: "‸").map { NSRange($0, in: text).location - 1 } ?? (plain as NSString).range(of: "/", options: .backwards).location
    return SlashMenu.opens(at: slash, in: plain)
}

/// The note after picking `command` with the caret at the end of `text`, or at its `‸`, and the `/` before it the
/// last one on that line, and the note with the caret marked `‸`.
private func pick(_ command: SlashCommand, _ text: String, inserting inserted: String = "", closesBrackets: Bool = false) -> String {
    let caret = text.range(of: "‸").map { NSRange($0, in: text).location } ?? (text as NSString).length
    let plain = text.replacingOccurrences(of: "‸", with: "")
    let slash = (plain as NSString).range(of: "/", options: .backwards, range: NSRange(location: 0, length: caret)).location
    let edit = SlashMenu.edit(
        for: command, in: plain, replacing: NSRange(location: slash, length: caret - slash), inserting: inserted, closesBrackets: closesBrackets
    )
    #expect(edit.change.edits.count <= 1)
    let result = NSMutableString(string: plain)
    for change in edit.change.edits.reversed() {
        result.replaceCharacters(in: change.range, with: change.replacement)
    }
    #expect(edit.change.selection.length == 0)
    result.insert("‸", at: edit.change.selection.location)
    return result as String
}

@Suite struct SlashMenuTriggerTests {
    @Test func opensAtTheStartOfALineOrAfterASpace() {
        #expect(opens("/"))
        #expect(opens("Intro\n/"))
        #expect(opens("Some text /"))
        #expect(opens("Some text\t/"))
        #expect(opens("- /"))
        #expect(opens("> /"))
        #expect(opens("- [ ] /"))
    }

    @Test func staysClosedInsideAWordADateOrAWebAddress() {
        #expect(!opens("and/"))
        #expect(!opens("1/"))
        #expect(!opens("On 1/‸2"))
        #expect(!opens("https:/"))
        #expect(!opens("https://"))
        #expect(!opens("https://example.com/"))
    }

    @Test func staysClosedInCodeAndTheFrontmatter() {
        #expect(!opens("Run `ls /"))
        #expect(opens("Run `ls` /"))
        #expect(!opens("```\ncd /"))
        #expect(!opens("```sh\n/"))
        #expect(opens("```\ncode\n```\n/"))
        #expect(!opens("---\ntitle: /‸\n---\nText"))
        #expect(opens("---\ntitle: x\n---\n/"))
    }

    @Test func staysClosedOnATableRowAndInALinkBeingTyped() {
        #expect(!opens("| a | /"))
        #expect(!opens("> | a | /"))
        #expect(!opens("See [[Projetos /"))
        #expect(opens("See [[Projetos]] /"))
    }

    @Test func readsWhatsTypedAfterTheSlash() {
        #expect(SlashMenu.query(in: "/", slash: 0, caret: 1) == "")
        #expect(SlashMenu.query(in: "/hea", slash: 0, caret: 4) == "hea")
        #expect(SlashMenu.query(in: "x /heading 1", slash: 2, caret: 12) == "heading 1")
        #expect(SlashMenu.query(in: "/hea", slash: 0, caret: 2) == "h")
    }

    @Test func closesOnceTheCaretOrTheTextLeavesTheSlash() {
        #expect(SlashMenu.query(in: "/", slash: 0, caret: 0) == nil)
        #expect(SlashMenu.query(in: "x", slash: 0, caret: 1) == nil)
        #expect(SlashMenu.query(in: "/ ", slash: 0, caret: 2) == nil)
        #expect(SlashMenu.query(in: "/a/", slash: 0, caret: 3) == nil)
        #expect(SlashMenu.query(in: "/[[", slash: 0, caret: 3) == nil)
        #expect(SlashMenu.query(in: "/a\nb", slash: 0, caret: 4) == nil)
    }
}

/// Where a keystroke that typed `typed` opens the menu, with the caret at the `‸` in `text`.
private func opening(typed: String?, _ text: String) -> Int? {
    let caret = text.range(of: "‸").map { NSRange($0, in: text).location } ?? (text as NSString).length
    let plain = text.replacingOccurrences(of: "‸", with: "")
    let preview = LivePreview.analyze(plain)
    return SlashMenu.opening(typed: typed, in: plain, selection: NSRange(location: caret, length: 0), isInCode: preview.isInsideCode)
}

@Suite struct SlashMenuOpeningTests {
    @Test func opensForASlashJustTyped() {
        #expect(opening(typed: "/", "/") == 0)
        #expect(opening(typed: "/", "a /") == 2)
        #expect(opening(typed: "/", "Intro\n/‸\nMore") == 6)
    }

    @Test func staysClosedForAnEditNoKeystrokeMade() {
        // Backspace back to a `/`, a word deleted after an old one, a pasted `/` and Undo putting one back.
        #expect(opening(typed: nil, "a /") == nil)
        #expect(opening(typed: nil, "See /‸ here") == nil)
        #expect(opening(typed: nil, "/") == nil)
    }

    @Test func staysClosedForAKeystrokeThatTypedMoreThanTheSlash() {
        #expect(opening(typed: "x /", "x /") == nil)
        #expect(opening(typed: "//", "a //") == nil)
        #expect(opening(typed: "h", "a /‸h") == nil)
    }

    @Test func staysClosedWithTextSelected() {
        let opened = SlashMenu.opening(typed: "/", in: "a /b", selection: NSRange(location: 3, length: 1)) { _ in false }
        #expect(opened == nil)
    }

    @Test func keepsTheRulesForWhereItOpens() {
        #expect(opening(typed: "/", "and/") == nil)
        #expect(opening(typed: "/", "On 1/‸2") == nil)
        #expect(opening(typed: "/", "Run `ls /") == nil)
        #expect(opening(typed: "/", "```\ncd /") == nil)
        #expect(opening(typed: "/", "| a | /") == nil)
        #expect(opening(typed: "/", "See [[Projetos /") == nil)
    }
}

/// Where the menu's `/` is after an edit, with the menu open at `open` before it and the caret at the `‸` in `text`.
/// `typed` is what the keystroke typed, or nil when no keystroke made the edit.
private func slashAfterEdit(open: Int?, typed: String?, _ text: String) -> Int? {
    let caret = text.range(of: "‸").map { NSRange($0, in: text).location } ?? (text as NSString).length
    let plain = text.replacingOccurrences(of: "‸", with: "")
    let preview = LivePreview.analyze(plain)
    return SlashMenu.slashAfterEdit(
        open: open, typed: typed, in: plain, selection: NSRange(location: caret, length: 0), isInCode: preview.isInsideCode
    )
}

@Suite struct SlashMenuFollowingTests {
    @Test func followsBackspaceThroughTheQueryUntilTheSlashGoes() {
        #expect(slashAfterEdit(open: 2, typed: nil, "a /h") == 2)
        #expect(slashAfterEdit(open: 2, typed: nil, "a /") == 2)
        #expect(slashAfterEdit(open: 2, typed: nil, "a ") == nil)
    }

    @Test func staysClosedAfterBackspaceBackToASlash() {
        #expect(slashAfterEdit(open: nil, typed: nil, "a /") == nil)
        #expect(slashAfterEdit(open: nil, typed: nil, "See /‸ here") == nil)
    }

    @Test func opensOnlyForASlashJustTyped() {
        #expect(slashAfterEdit(open: nil, typed: "/", "a /") == 2)
        #expect(slashAfterEdit(open: nil, typed: "h", "a /h") == nil)
    }

    @Test func followsWhatsTypedAfterTheSlash() {
        #expect(slashAfterEdit(open: 2, typed: "h", "a /h") == 2)
        #expect(slashAfterEdit(open: 2, typed: " ", "a / ") == nil)
    }

    @Test func movesToASlashTypedOnceTheQueryEnds() {
        #expect(slashAfterEdit(open: 2, typed: "/", "a /x /") == 5)
    }

    @Test func closesWhenTextIsSelected() {
        let next = SlashMenu.slashAfterEdit(open: 2, typed: nil, in: "a /he", selection: NSRange(location: 3, length: 2)) { _ in false }
        #expect(next == nil)
    }
}

@Suite struct SlashMenuMatchTests {
    private let all = SlashCommand.available(templates: true, insertsTemplates: true)

    private func titles(_ query: String) -> [String] {
        SlashMenu.matches(query, in: all).map(\.command.title)
    }

    @Test func listsEveryCommandInOrderForAnEmptyQuery() {
        #expect(titles("") == all.map(\.title))
        #expect(all.first == .heading1)
        #expect(all.last == .insertCurrentTime)
    }

    @Test func leavesTheTemplatesCommandsOutWhileThePluginIsOff() {
        #expect(!SlashCommand.available(templates: false, insertsTemplates: true).contains { $0.needsTemplates })
        let inCard = SlashCommand.available(templates: true, insertsTemplates: false)
        #expect(!inCard.contains(.insertTemplate))
        #expect(inCard.contains(.insertCurrentDate))
        #expect(inCard.contains(.insertCurrentTime))
    }

    @Test func findsCommandsByTheirTitleOrOtherWords() {
        #expect(titles("h2").first == "Heading 2")
        #expect(titles("heading 3").first == "Heading 3")
        #expect(titles("todo").first == "To-do list")
        #expect(titles("bul").first == "Bulleted list")
        #expect(titles("num").first == "Numbered list")
        #expect(titles("hr").first == "Divider")
        #expect(titles("code").first == "Code block")
        #expect(titles("latex").first == "Math block")
        #expect(titles("today").first == "Insert current date")
        #expect(titles("link").first == "Link to note")
        #expect(titles("xyz").isEmpty)
    }

    @Test func takesOtherWordsOnlyFromTheirStart() {
        #expect(titles("he") == ["Heading 1", "Heading 2", "Heading 3"])
        #expect(titles("check") == ["To-do list"])
    }

    @Test func boldsTheLettersOfTheTitleThatMatched() {
        let match = SlashMenu.matches("cb", in: all).first { $0.command == .codeBlock }
        #expect(match?.highlights == [0, 5])
    }

    @Test func closesWhenNothingMatchesAfterASpace() {
        #expect(SlashMenu.closesWithoutMatches("foo bar"))
        #expect(!SlashMenu.closesWithoutMatches("foo"))
    }
}

@Suite struct SlashMenuEditTests {
    @Test func turnsTheLineIntoAHeading() {
        #expect(pick(.heading1, "/") == "# ‸")
        #expect(pick(.heading2, "Intro /h2") == "## Intro ‸")
        #expect(pick(.heading3, "- item /h3") == "### item ‸")
        #expect(pick(.heading1, "Above\n/head‸\nBelow") == "Above\n# ‸\nBelow")
    }

    @Test func turnsTheLineIntoAToDoWithoutCheckingATask() {
        #expect(pick(.todoList, "/todo") == "- [ ] ‸")
        #expect(pick(.todoList, "Buy milk /todo") == "- [ ] Buy milk ‸")
        #expect(pick(.todoList, "- item /todo") == "- [ ] item ‸")
        #expect(pick(.todoList, "1. item /todo") == "1. [ ] item ‸")
        #expect(pick(.todoList, "- [ ] task /todo") == "- [ ] task ‸")
        #expect(pick(.todoList, "- [x] done /todo") == "- [x] done ‸")
    }

    @Test func turnsTheLineIntoAListWithoutTakingItsMarkerOff() {
        #expect(pick(.bulletedList, "/") == "- ‸")
        #expect(pick(.bulletedList, "- item /bul") == "- item ‸")
        #expect(pick(.bulletedList, "* item /bul") == "* item ‸")
        #expect(pick(.bulletedList, "- [x] done /bul") == "- done ‸")
        #expect(pick(.numberedList, "/") == "1. ‸")
        #expect(pick(.numberedList, "1. a\n/num") == "1. a\n2. ‸")
        #expect(pick(.numberedList, "3. c /num") == "3. c ‸")
        #expect(pick(.numberedList, "- item /num") == "1. item ‸")
    }

    @Test func turnsTheLineIntoAQuote() {
        #expect(pick(.quote, "/") == "> ‸")
        #expect(pick(.quote, "Text /quote") == "> Text ‸")
        #expect(pick(.quote, "- item /quote") == "> item ‸")
        #expect(pick(.quote, "## Title /quote") == "> Title ‸")
        #expect(pick(.quote, "> quoted /quote") == "> quoted ‸")
    }

    @Test func putsTheLineInACallout() {
        #expect(pick(.callout, "/") == "> [!note] ‸")
        #expect(pick(.callout, "- /") == "> [!note] ‸")
        #expect(pick(.callout, "Text /callout") == "> [!note]\n> Text ‸")
        #expect(pick(.callout, "> [!tip]+ Título\n> Texto /callout") == "> [!tip]+ Título\n> > [!note]\n> > Texto ‸")
        #expect(pick(.callout, "> [!tip] Título\n> /callout") == "> [!tip] Título\n> > [!note] ‸")
        #expect(pick(.callout, "> [!warning] /callout‸\n> corpo") == "> [!note]\n> > [!warning] ‸\n> > corpo")
    }

    @Test func turnsTheLineIntoACodeOrMathBlock() {
        #expect(pick(.codeBlock, "/code") == "```\n‸\n```")
        #expect(pick(.codeBlock, "Intro\n/code‸\nAfter") == "Intro\n```\n‸\n```\nAfter")
        #expect(pick(.codeBlock, "print(1) /code") == "```\nprint(1)‸\n```")
        #expect(pick(.codeBlock, "> /code") == "> ```\n> ‸\n> ```")
        #expect(pick(.codeBlock, "- /code") == "```\n‸\n```")
        #expect(pick(.codeBlock, "> [!tip] Title /code") == "> [!tip] Title \n> ```\n> ‸\n> ```")
        #expect(pick(.mathBlock, "/math") == "$$\n‸\n$$")
        #expect(pick(.mathBlock, "x^2 /math") == "$$\nx^2‸\n$$")
    }

    @Test func putsATableOnAnEmptyLineOrUnderTheLine() {
        let empty = SlashMenu.edit(for: .table, in: "/table", replacing: NSRange(location: 0, length: 6))
        #expect(empty.table == 0)
        #expect(pick(.table, "/table") == MarkdownTable.emptyTable.joined(separator: "\n") + "\n‸")
        #expect(pick(.table, "Text /table") == "Text \n\n" + MarkdownTable.emptyTable.joined(separator: "\n") + "\n‸")
        let below = SlashMenu.edit(for: .table, in: "Text /table", replacing: NSRange(location: 5, length: 6))
        #expect(below.table == 7)
        let rows = MarkdownTable.emptyTable.map { "> " + $0 }.joined(separator: "\n")
        #expect(pick(.table, "> [!note] T\n> um\n> /table‸\n> dois") == "> [!note] T\n> um\n> \n" + rows + "\n>‸\n> dois")
        #expect(pick(.table, "> um\n> /table‸\n> dois") == "> um\n> \n\n" + MarkdownTable.emptyTable.joined(separator: "\n") + "\n‸\n> dois")
    }

    @Test func putsADividerOnAnEmptyLineOrUnderTheLine() {
        #expect(pick(.divider, "Para\n/hr") == "Para\n\n---\n‸")
        #expect(pick(.divider, "Para\n\n/hr") == "Para\n\n---\n‸")
        #expect(pick(.divider, "Para\n\n- /hr") == "Para\n\n---\n‸")
        #expect(pick(.divider, "Text /hr") == "Text \n\n---\n‸")
        #expect(pick(.divider, "> [!warning] /hr‸\n> corpo") == "> [!warning] \n>\n> ---\n> ‸\n> corpo")
        #expect(pick(.divider, "> [!note] T\n> um\n> /hr‸\n> dois") == "> [!note] T\n> um\n>\n> ---\n> ‸\n> dois")
    }

    @Test func startsALinkOrAnEmbed() {
        #expect(pick(.linkToNote, "See /link") == "See [[‸")
        #expect(pick(.linkToNote, "See /link", closesBrackets: true) == "See [[‸]]")
        #expect(pick(.embed, "/emb‸ after") == "![[‸ after")
        #expect(pick(.embed, "/emb", closesBrackets: true) == "![[‸]]")
    }

    @Test func insertsTheDateOrTimeOrJustTakesTheSlashAwayForATemplate() {
        #expect(pick(.insertCurrentDate, "Due /date", inserting: "2026-12-01") == "Due 2026-12-01‸")
        #expect(pick(.insertCurrentTime, "/time‸ ok", inserting: "21:30") == "21:30‸ ok")
        #expect(pick(.insertTemplate, "Top /tem‸plate") == "Top ‸plate")
    }

    @Test func keepsTheRestOfTheNote() {
        let text = "# Title\n\nFirst /h2\n\nLast"
        #expect(pick(.heading2, text.replacingOccurrences(of: "/h2", with: "/h2‸")) == "# Title\n\n## First ‸\n\nLast")
    }

    @Test func countsInUTF16() {
        #expect(pick(.heading1, "Café 🚀 /h1") == "# Café 🚀 ‸")
        #expect(pick(.insertCurrentDate, "🚀 /d", inserting: "hoje") == "🚀 hoje‸")
    }
}
