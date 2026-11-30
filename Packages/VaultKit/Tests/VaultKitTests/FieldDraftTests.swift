import Testing
@testable import VaultKit

@Suite struct FieldDraftTests {
    /// A change from disk, or an Undo, under a field nobody typed in shows in the field, and leaving the field
    /// doesn't write the old value back over it.
    @Test func anUntouchedFieldFollowsTheNote() {
        var draft = FieldDraft("draft")
        draft.valueChanged(to: "published")
        #expect(draft.text == "published")
        #expect(draft.commit() == nil)
    }

    @Test func typingWinsOverAChangeUnderIt() {
        var draft = FieldDraft("draft")
        draft.edit("review")
        draft.valueChanged(to: "published")
        #expect(draft.text == "review")
        #expect(draft.commit() == "review")
        // Once written, the field follows the note again, as it writes the value back.
        draft.valueChanged(to: "Review")
        #expect(draft.text == "Review")
        #expect(draft.commit() == nil)
    }

    @Test func escapeGoesBackToTheNotesValue() {
        var draft = FieldDraft("4")
        draft.edit("abc")
        draft.valueChanged(to: "5")
        draft.revert()
        #expect(draft.text == "5")
        #expect(draft.commit() == nil)
    }

    @Test func onlyWritesWhatChanged() {
        var draft = FieldDraft("4")
        draft.edit("45")
        draft.edit("4")
        #expect(draft.commit() == nil)
        draft.edit("abc")
        #expect(draft.commit() == "abc")
        // A value the note refused stays in the field, and leaving it doesn't try again.
        #expect(draft.text == "abc")
        #expect(draft.commit() == nil)
    }
}
