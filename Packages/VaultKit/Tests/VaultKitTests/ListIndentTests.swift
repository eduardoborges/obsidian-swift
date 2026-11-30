import Foundation
import Testing
@testable import VaultKit

/// Tab and Shift-Tab over a selection of list lines.
@Suite struct ListIndentTests {
    func indent(_ text: String, _ selected: String, outdent: Bool = false) -> String? {
        let selection = (text as NSString).range(of: selected)
        guard let edits = EditingRules.indentLines(in: text, selection: selection, outdent: outdent) else { return nil }
        return TextEdit.applying(edits, to: text)
    }

    @Test func nestsEverySelectedItemKeepingTheirNesting() {
        let text = "- a\n- b\n\t- c\n- d"
        #expect(indent(text, "b\n\t- c\n- d") == "- a\n\t- b\n\t\t- c\n\t- d")
    }

    @Test func unnestsEverySelectedItemThatCan() {
        let text = "- a\n\t- b\n\t\t- c\n    - d\n- e"
        #expect(indent(text, "b\n\t\t- c\n    - d\n- e", outdent: true) == "- a\n- b\n\t- c\n- d\n- e")
    }

    @Test func unnestingSpacedItemsKeepsTheirNesting() {
        #expect(indent("- a\n  - b\n    - c", "b\n    - c", outdent: true) == "- a\n- b\n  - c")
    }

    @Test func skipsListLinesInCode() {
        let text = "- a\n- b\n```\n- code\n```\n- c"
        #expect(indent(text, "b\n```\n- code\n```\n- c") == "- a\n\t- b\n```\n- code\n```\n\t- c")
        #expect(indent("- a\n\t- b\n```\n\t- code\n```", "b\n```\n\t- code", outdent: true) == "- a\n- b\n```\n\t- code\n```")
    }

    @Test func movesNothingWhenTheFirstItemHasNothingToNestUnder() {
        #expect(indent("- a\n- b", "a\n- b") == "- a\n- b")
        #expect(indent("Texto\n- a\n- b", "a\n- b") == "Texto\n- a\n- b")
        #expect(indent("- a\n- b", "a\n- b", outdent: true) == "- a\n- b")
    }

    @Test func leavesTheLineTheSelectionOnlyReachesTheStartOf() {
        let text = "- a\n- b\n- c"
        let selection = NSRange(location: 4, length: 4)
        let edits = EditingRules.indentLines(in: text, selection: selection, outdent: false)
        #expect(edits.map { TextEdit.applying($0, to: text) } == "- a\n\t- b\n- c")
    }

    @Test func worksInQuotesAndTasksAndSkipsOtherLines() {
        #expect(indent("> - a\n> - [ ] b\n> texto\n> 1. c", "b\n> texto\n> 1. c") == "> - a\n> \t- [ ] b\n> texto\n> \t1. c")
    }

    @Test func aSelectionWithNoListItemsIsLeftToTheTextView() {
        #expect(indent("um\ndois", "um\ndois") == nil)
        #expect(indent("```\n- a\n- b\n```", "a\n- b") == nil)
    }
}
