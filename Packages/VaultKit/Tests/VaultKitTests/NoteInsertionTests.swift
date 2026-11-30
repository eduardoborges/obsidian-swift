import Foundation
import Testing
@testable import VaultKit

@Suite struct NoteInsertionTests {
    private func append(_ content: String, to text: String, heading: String? = nil, spacing: ObsidianURI.Spacing = .auto) -> String {
        NoteInsertion.inserting(content, into: text, at: .end, heading: heading, spacing: spacing)
    }

    private func prepend(_ content: String, to text: String, heading: String? = nil, spacing: ObsidianURI.Spacing = .auto) -> String {
        NoteInsertion.inserting(content, into: text, at: .start, heading: heading, spacing: spacing)
    }

    // The expected text follows Obsidian 1.15.1's `insertIntoFile` and `insertIntoHeadingSection`, run under Node
    // with the same inputs.

    // MARK: The whole note

    @Test func appendsWithTheSpacingAsked() {
        // Obsidian puts the separator after the note's last line break, so `newline` leaves a blank line.
        #expect(append("b", to: "a\n") == "a\n\nb")
        #expect(append("b", to: "a\n", spacing: .newline) == "a\n\nb")
        #expect(append("b", to: "a\n", spacing: .inline) == "a\nb")
        #expect(append("b", to: "a") == "a\n\nb")
        #expect(append("b", to: "a\n\n\n", spacing: .newline) == "a\n\n\n\nb")
        #expect(append("b", to: "") == "b")
        #expect(append("x\n", to: "abc\n") == "abc\n\nx\n")
    }

    @Test func neverJoinsTheLastLine() {
        // The text starts after the note's last line break, so a heading on the last line keeps its name.
        #expect(append("x", to: "## Plano\n- a\n\n## Log\n", spacing: .inline) == "## Plano\n- a\n\n## Log\nx")
    }

    @Test func usesTheNotesLineBreaks() {
        #expect(append("x", to: "a\r\nb\r\n") == "a\r\nb\r\n\r\nx")
    }

    @Test func prependsAfterTheProperties() {
        #expect(prepend("b", to: "a\n") == "b\n\na\n")
        #expect(prepend("b", to: "a\n", spacing: .newline) == "b\na\n")
        #expect(prepend("b", to: "a\n", spacing: .inline) == "ba\n")
        #expect(prepend("b", to: "---\ntags: [x]\n---\na\n") == "---\ntags: [x]\n---\nb\n\na\n")
        #expect(prepend("b", to: "---\ntags: [x]\n---\n") == "---\ntags: [x]\n---\nb")
        #expect(append("b", to: "---\ntags: [x]\n---\n") == "---\ntags: [x]\n---\nb")
    }

    // MARK: A heading's section

    private let note = """
        # Dia

        ## Tasks
        - a

        ## Log
        - 9h café
        ### Detalhe
        texto

        ## Fim
        """

    @Test func appendsAtTheEndOfTheSection() {
        let appended = append("- b", to: note, heading: "Tasks", spacing: .newline)
        #expect(appended.contains("## Tasks\n- a\n- b\n\n## Log"))
        // A subheading belongs to its section, so the text goes after it.
        let log = append("- 10h reunião", to: note, heading: "Log", spacing: .newline)
        #expect(log.contains("### Detalhe\ntexto\n- 10h reunião\n\n## Fim"))
    }

    @Test func prependsRightUnderTheHeading() {
        let prepended = prepend("- primeiro", to: note, heading: "Log", spacing: .newline)
        #expect(prepended.contains("## Log\n- primeiro\n- 9h café"))
        let auto = prepend("- primeiro", to: note, heading: "Tasks")
        #expect(auto.contains("## Tasks\n- primeiro\n\n- a\n"))
    }

    @Test func findsTheHeadingAsLinksDo() {
        // Case and punctuation don't count, as for `[[Note#tasks]]`.
        #expect(append("- b", to: note, heading: "tasks", spacing: .newline).contains("- a\n- b\n"))
    }

    @Test func findsTheSectionUnderASetextHeading() {
        let text = "Log\n===\n- a\n\nB\n===\n- c\n"
        #expect(prepend("X", to: text, heading: "Log", spacing: .newline) == "Log\n===\nX\n- a\n\nB\n===\n- c\n")
        #expect(append("X", to: text, heading: "Log", spacing: .newline) == "Log\n===\n- a\nX\n\nB\n===\n- c\n")
        #expect(append("X", to: "Log\n---\ntexto\n", heading: "Log", spacing: .newline) == "Log\n---\ntexto\nX\n")
    }

    @Test func fillsAnEmptySection() {
        #expect(append("x", to: "## Log\n## Next\n", heading: "Log") == "## Log\nx\n\n## Next\n")
        #expect(append("x", to: "## Log\n## Next\n", heading: "Log", spacing: .inline) == "## Log\nx\n## Next\n")
        #expect(append("x", to: "## Log\n", heading: "Log") == "## Log\nx\n\n")
        #expect(append("x", to: "## Log", heading: "Log") == "## Log\nx\n\n")
        #expect(prepend("x", to: "## Log\n", heading: "Log") == "## Log\nx\n\n")
    }

    @Test func addsAMissingHeadingAtTheEnd() {
        #expect(append("x", to: "texto\n", heading: "Log") == "texto\n\n## Log\nx")
        #expect(prepend("x", to: "texto\n", heading: "Log") == "texto\n\n## Log\nx")
        #expect(append("x", to: "", heading: "Log") == "## Log\nx")
    }

    @Test func ignoresHeadingsInCode() {
        let text = "```\n## Log\n```\n"
        #expect(append("x", to: text, heading: "Log") == text + "\n## Log\nx")
    }

    // MARK: Properties

    @Test func mergesTheContentsProperties() {
        let merged = append("---\ntags: [b]\nstatus: novo\n---\nTexto", to: "---\ntags:\n  - a\n---\nCorpo\n")
        #expect(merged == "---\ntags:\n  - a\n  - b\nstatus: novo\n---\nCorpo\n\nTexto")
    }

    @Test func addsNothingToTheTextForContentThatIsOnlyProperties() {
        #expect(append("---\ntags: [x]\n---\n", to: "abc\n") == "---\ntags: [x]\n---\nabc\n")
    }

    @Test func givesANoteWithoutPropertiesTheContentsBlock() {
        let merged = prepend("---\nstatus: novo\n---\nTexto", to: "Corpo\n")
        #expect(merged == "---\nstatus: novo\n---\nTexto\n\nCorpo\n")
    }
}

@Suite struct PropertyMergeTests {
    private func merge(_ template: String, into note: String) -> String {
        PropertyMerge.merging(template, into: note)
    }

    @Test func addsMissingPropertiesAsTheTemplateWritesThem() {
        let template = "---\ndata: 2026-11-30\ntributo: \nobs:\n---\n"
        #expect(merge(template, into: "---\ntitulo: X\n---\nTexto") == "---\ntitulo: X\ndata: 2026-11-30\ntributo: \nobs:\n---\nTexto")
    }

    // The expected values follow Obsidian 1.15.1's `xg`, run under Node with the same inputs.

    @Test func takesTheTemplatesValue() {
        #expect(merge("---\nstatus: novo\n---\n", into: "---\nstatus: feito\n---\n") == "---\nstatus: novo\n---\n")
        // In its place, as the template writes it, and the note's other lines stay.
        #expect(merge("---\ndata: 2026-11-30\n---\n", into: "---\ndata: 2020-01-01 # velha\nobs: algo\n---\nTexto")
            == "---\ndata: 2026-11-30\nobs: algo\n---\nTexto")
        #expect(merge("---\ndone: true\n---\n", into: "---\ndone: false\n---\n") == "---\ndone: true\n---\n")
    }

    @Test func keepsTheNotesValueWhereTheTemplatesIsEmpty() {
        #expect(merge("---\nstatus:\n---\n", into: "---\nstatus: feito\n---\n") == "---\nstatus: feito\n---\n")
    }

    @Test func fillsEmptyValues() {
        #expect(merge("---\nstatus: novo\n---\n", into: "---\nstatus:\n---\n") == "---\nstatus: novo\n---\n")
        #expect(merge("---\ndata: 2026-11-30\n---\n", into: "---\ndata: \"\"\n---\n") == "---\ndata: 2026-11-30\n---\n")
        #expect(merge("---\nvalor: 5\n---\n", into: "---\nvalor: 0\n---\n") == "---\nvalor: 5\n---\n")
    }

    @Test func joinsLists() {
        let note = "---\ntags:\n  - a\n  - b\n---\n"
        #expect(merge("---\ntags: [b, c, c]\n---\n", into: note) == "---\ntags:\n  - a\n  - b\n  - c\n---\n")
        // A single value takes the place of a list, and a list of a single value.
        #expect(merge("---\ntags: c\n---\n", into: note) == "---\ntags: c\n---\n")
        #expect(merge("---\ntags: [b]\n---\n", into: "---\ntags: a\n---\n") == "---\ntags: [b]\n---\n")
    }

    @Test func keepsTheNotesLineBreaks() {
        #expect(merge("---\nstatus: novo\nobs:\n---\n", into: "---\r\nstatus: feito\r\n---\r\n") == "---\r\nstatus: novo\r\nobs:\r\n---\r\n")
    }

    @Test func putsTheBlockOnTopOfANoteWithout() {
        let template = "---\n# comentário\nstatus: \n---\n"
        #expect(merge(template, into: "Texto") == "---\n# comentário\nstatus: \n---\nTexto")
        #expect(merge("---\na: 1\n---", into: "Texto") == "---\na: 1\n---\nTexto")
    }

    @Test func leavesFrontmatterItCantReadAlone() {
        #expect(merge("---\n: [\n---\n", into: "---\na: 1\n---\n") == "---\na: 1\n---\n")
        #expect(merge("---\nb: 2\n---\n", into: "---\n{\"a\": 1}\n---\n") == "---\n{\"a\": 1}\n---\n")
        #expect(merge("Sem propriedades", into: "---\na: 1\n---\n") == "---\na: 1\n---\n")
    }
}

@Suite struct TextEditChangeTests {
    private func apply(_ edit: TextEdit?, to text: String) -> String {
        guard let edit else { return text }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    @Test func coversOnlyWhatChanged() {
        let edit = TextEdit.change(from: "abc def", to: "abc XYZ def")
        #expect(edit?.range == NSRange(location: 4, length: 0))
        #expect(edit?.replacement == "XYZ ")
        #expect(TextEdit.change(from: "same", to: "same") == nil)
        #expect(apply(TextEdit.change(from: "", to: "new"), to: "") == "new")
        #expect(apply(TextEdit.change(from: "old", to: ""), to: "old") == "")
    }

    @Test func keepsSurrogatePairsWhole() {
        for (old, new) in [("a😀b", "a😃b"), ("😀", "😀😀"), ("x😀", "x😃"), ("😀y", "😃y")] {
            let edit = TextEdit.change(from: old, to: new)
            #expect(apply(edit, to: old) == new)
            if let edit {
                #expect(String((old as NSString).substring(with: edit.range)).unicodeScalars.allSatisfy { $0.value != 0xFFFD })
            }
        }
    }
}
