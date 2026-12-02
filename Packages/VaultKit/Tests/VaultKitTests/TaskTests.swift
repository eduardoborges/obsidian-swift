import Foundation
import Testing
@testable import VaultKit

/// Tasks as Obsidian reads them: any character in the box counts as done, and numbered items take tasks too.
@Suite struct TaskTests {
    func apply(_ edit: TextEdit?, to text: String) -> String? {
        guard let edit else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func visible(_ text: String, caret: Int) -> String {
        let hidden = LivePreview.analyze(text).hiddenRanges(for: NSRange(location: caret, length: 0))
        let nsText = text as NSString
        return (0..<nsText.length)
            .filter { index in !hidden.contains { $0.contains(index) } }
            .map { nsText.substring(with: NSRange(location: $0, length: 1)) }
            .joined()
    }

    // MARK: Toggling

    @Test(arguments: [
        ("- [ ] a", "- [x] a"),
        ("- [x] a", "- [ ] a"),
        ("- [X] a", "- [ ] a"),
        ("- [/] a", "- [ ] a"),
        ("- [-] a", "- [ ] a"),
        ("- [✅] a", "- [ ] a"),
        ("* [ ]", "* [x]"),
        ("1. [ ] a", "1. [x] a"),
        ("12) [?] a", "12) [ ] a"),
        ("> - [ ] a", "> - [x] a"),
        ("\t- [ ] a", "\t- [x] a"),
    ])
    func togglesAnyBoxInBulletsAndNumbers(text: String, toggled: String) {
        #expect(apply(EditingRules.toggleTask(in: text, at: 0), to: text) == toggled)
    }

    @Test(arguments: ["- a", "- [ab] a", "- [] a", "- [x](url)", "1. a", "[ ] a", "- [[Note]]"])
    func leavesLinesThatArentTasks(text: String) {
        #expect(EditingRules.toggleTask(in: text, at: 0) == nil)
    }

    @Test func togglesByLine() {
        let note = "---\na: 1\n---\n- [ ] um\n- [/] dois\n"
        #expect(apply(EditingRules.toggleTask(in: note, line: 3), to: note) == "---\na: 1\n---\n- [x] um\n- [/] dois\n")
        #expect(apply(EditingRules.toggleTask(in: note, line: 4), to: note) == "---\na: 1\n---\n- [ ] um\n- [ ] dois\n")
        #expect(EditingRules.toggleTask(in: note, line: 5) == nil)
        #expect(EditingRules.toggleTask(in: note, line: 9) == nil)
        #expect(EditingRules.toggleTask(in: "- [ ] a", line: 1) == nil)
    }

    /// Reading view numbers lines as cmark does, which breaks them only at LF, CR and CRLF.
    @Test(arguments: ["\u{2028}", "\u{2029}", "\u{85}"])
    func countsLinesAsReadingViewDoes(separator: String) throws {
        let note = "para\(separator)more\n- [ ] one\r\n- [x] two\n"
        guard case .list(let list) = try #require(ReadingModel.blocks(for: note).last) else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.line) == [1, 2])
        #expect(apply(EditingRules.toggleTask(in: note, line: 1), to: note) == "para\(separator)more\n- [x] one\r\n- [x] two\n")
        #expect(apply(EditingRules.toggleTask(in: note, line: 2), to: note) == "para\(separator)more\n- [ ] one\r\n- [ ] two\n")
    }

    /// An item that starts on its parent's line shows its box there in reading view.
    @Test(arguments: [("- - [ ] a", "- - [x] a"), ("1. - [x] a", "1. - [ ] a"), ("- 2) [/] a", "- 2) [ ] a")])
    func togglesATaskThatStartsOnItsParentsLine(text: String, toggled: String) {
        #expect(apply(EditingRules.toggleTask(in: text, line: 0), to: text) == toggled)
    }

    /// Reading view's Undo of a toggle. A toggle writes a single space or `x`, so checking only that character at its
    /// old offset would match almost anywhere.
    @Test func undoingAToggleOnlyTakesBackTheTextItLeft() throws {
        let note = "See [[Old]]\n- [x] buy milk\n"
        let toggle = TextRevision(try #require(EditingRules.toggleTask(in: note, line: 1)), in: note)
        #expect(toggle.after == "See [[Old]]\n- [ ] buy milk\n")

        let undo = try #require(toggle.reversed(from: toggle.after))
        #expect(undo.after == note)
        // Redo is the way back from the undo.
        #expect(undo.reversed(from: note)?.after == toggle.after)

        // A rename's link update, or the file reloading with a line on top, gives no way back.
        #expect(toggle.reversed(from: "See [[Older]]\n- [ ] buy milk\n") == nil)
        #expect(toggle.reversed(from: "Hey you\n- [ ] buy milk\n") == nil)
    }

    // MARK: Editing

    @Test func enterContinuesWithAnEmptyBox() {
        #expect(apply(EditingRules.newline(in: "1. [ ] um", at: 9), to: "1. [ ] um") == "1. [ ] um\n2. [ ] ")
        #expect(apply(EditingRules.newline(in: "- [/] um", at: 8), to: "- [/] um") == "- [/] um\n- [ ] ")
        // An empty numbered task ends the list.
        #expect(apply(EditingRules.newline(in: "1. a\n2. [ ] ", at: 12), to: "1. a\n2. [ ] ") == "1. a\n")
        #expect(apply(EditingRules.newline(in: "- [ ]", at: 5), to: "- [ ]") == "")
    }

    @Test func backspaceAfterATasksBoxTurnsItIntoText() {
        #expect(apply(EditingRules.deleteBackward(in: "1. [ ] a", at: 7), to: "1. [ ] a") == "a")
        #expect(apply(EditingRules.deleteBackward(in: "- [/] a", at: 6), to: "- [/] a") == "a")
        #expect(apply(EditingRules.deleteBackward(in: "> - [x] a", at: 8), to: "> - [x] a") == "> a")
    }

    @Test func bracketsAfterAMarkerMakeTheItemATask() {
        #expect(apply(EditingRules.shortcut(in: "- []", at: 4, typing: " "), to: "- []") == "- [ ] ")
        #expect(apply(EditingRules.shortcut(in: "3. []", at: 5, typing: " "), to: "3. []") == "3. [ ] ")
        #expect(apply(EditingRules.shortcut(in: "> []", at: 4, typing: " "), to: "> []") == "> - [ ] ")
        #expect(EditingRules.shortcut(in: "- [ ] []", at: 8, typing: " ") == nil)
        #expect(EditingRules.shortcut(in: "a []", at: 4, typing: " ") == nil)
    }

    // MARK: Editor

    @Test func theEditorReadsAnyBoxAndNumberedTasks() {
        let text = "- [/] a\n1. [ ] b\n2. [x] c\n- [-] d\n3. e\n"
        let preview = LivePreview.analyze(text)
        #expect(preview.blocks.map(\.kind) == [.task(isDone: true), .task(isDone: false), .task(isDone: true), .task(isDone: true), .ordered])
        // Numbers show and boxes hide, until the caret is on the number or the box.
        #expect(visible(text, caret: (text as NSString).length) == "a\n1. b\n2. c\nd\n3. e\n")
        let numbered = (text as NSString).range(of: "1. [ ]")
        #expect(visible(text, caret: numbered.location) == "a\n1. [ ] b\n2. c\nd\n3. e\n")
        #expect(visible(text, caret: NSMaxRange(numbered)) == "a\n1. [ ] b\n2. c\nd\n3. e\n")
        #expect(visible(text, caret: NSMaxRange(numbered) + 1) == "a\n1. b\n2. c\nd\n3. e\n")
        let boxes = preview.hidden.filter(\.holdsCheckbox).map { (text as NSString).substring(with: $0.range) }
        #expect(boxes == ["[ ] ", "[x] "])
        // The checkbox goes where the box is, after the number.
        #expect((text as NSString).substring(with: preview.blocks[1].markerRange) == "[ ] ")
        #expect((text as NSString).substring(with: preview.blocks[4].markerRange) == "3. ")
    }

    @Test func aBoxWithNothingAfterItIsATask() {
        #expect(LivePreview.analyze("- [ ]").blocks.map(\.kind) == [.task(isDone: false)])
        #expect(visible("- [ ]\n", caret: 6) == "\n")
        // Right after the `]` the caret is still on the box, which shows.
        #expect(visible("- [ ]", caret: 5) == "- [ ]")
    }

    // MARK: Reading view

    @Test func readingViewReadsAnyBoxAndTakesItOff() throws {
        let blocks = ReadingModel.blocks(for: "- [/] a\n- [-] b\n- [ ] c\n- [ab] d\n")
        guard case .list(let list) = try #require(blocks.first) else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.isDone) == [true, true, false, nil])
        #expect(list.items.map { item -> String in
            guard case .paragraph(let runs) = item.blocks.first else { return "" }
            return runs.plainText
        } == ["a", "b", "c", "[ab] d"])
    }

    @Test func numberedItemsTakeTasks() throws {
        guard case .list(let list) = try #require(ReadingModel.blocks(for: "1. [x] a\n2. [?] b\n3. c").first) else {
            Issue.record("expected a list")
            return
        }
        #expect(list.isOrdered)
        #expect(list.items.map(\.isDone) == [true, true, nil])
    }

    @Test func itemsKnowTheirLineInTheNote() throws {
        let note = "---\na: 1\n---\n# T\n\n- [ ] um\n\t- [x] dois\n\n> [!todo] Lista\n> - [ ] três\n"
        let blocks = ReadingModel.blocks(for: note)
        guard case .list(let list) = blocks[1], case .callout(let callout) = blocks[2],
              case .list(let inner) = try #require(list.items.first?.blocks.last),
              case .list(let calloutList) = try #require(callout.blocks.first) else {
            Issue.record("expected lists")
            return
        }
        #expect(list.items.map(\.line) == [5])
        #expect(inner.items.map(\.line) == [6])
        #expect(calloutList.items.map(\.line) == [9])
    }

    /// Every task reading view shows toggles on its own line, and only that task changes.
    @Test func everyTaskInTheSampleVaultTogglesOnItsLine() throws {
        let files = try #require(FileManager.default.enumerator(at: sampleVault, includingPropertiesForKeys: nil))
        var checked = 0
        for case let url as URL in files where url.pathExtension == "md" {
            let note = try String(contentsOf: url, encoding: .utf8)
            for (index, item) in Self.tasks(in: ReadingModel.blocks(for: note)).enumerated() {
                let line = try #require(item.line)
                let toggled = try #require(apply(EditingRules.toggleTask(in: note, line: line), to: note), "\(url.lastPathComponent) line \(line)")
                var expected = Self.tasks(in: ReadingModel.blocks(for: note)).map(\.isDone)
                expected[index] = expected[index] == true ? false : true
                #expect(Self.tasks(in: ReadingModel.blocks(for: toggled)).map(\.isDone) == expected, "\(url.lastPathComponent) line \(line)")
                checked += 1
            }
        }
        #expect(checked > 0)
    }

    static func tasks(in blocks: [Block]) -> [ListBlock.Item] {
        blocks.flatMap { block -> [ListBlock.Item] in
            switch block {
            case .list(let list): list.items.flatMap { ($0.isDone == nil ? [] : [$0]) + tasks(in: $0.blocks) }
            case .quote(let blocks): tasks(in: blocks)
            case .callout(let callout): tasks(in: callout.blocks)
            case .anchored(_, let block): tasks(in: [block])
            default: []
            }
        }
    }
}
