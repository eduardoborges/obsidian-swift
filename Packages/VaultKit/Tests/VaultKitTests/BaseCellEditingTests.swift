import Foundation
import Testing
@testable import VaultKit

/// The suggestions and the date picker of a base cell being edited.
@Suite struct BaseCellEditingTests {
    @Test func suggestsNotesAfterTwoBrackets() {
        #expect(BaseCellCompletion.query(in: "[[Dun", type: .text) == .note("Dun"))
        #expect(BaseCellCompletion.query(in: "see [[", type: .text) == .note(""))
        #expect(BaseCellCompletion.query(in: "[[Duna]]", type: .text) == nil)
        #expect(BaseCellCompletion.query(in: "Duna", type: .text) == nil)
        // Only the last item of a list.
        #expect(BaseCellCompletion.query(in: "[[Duna]], [[Sap", type: .list) == .note("Sap"))
        // A note's name can have a comma.
        #expect(BaseCellCompletion.query(in: "[[Duna, x", type: .list) == .note("Duna, x"))
        #expect(BaseCellCompletion.query(in: "Ana, [[Smith, J", type: .list) == .note("Smith, J"))
        #expect(BaseCellCompletion.query(in: "[[Smith, John]], [[Sap", type: .list) == .note("Sap"))
        #expect(BaseCellCompletion.query(in: "[[Duna", type: .number) == nil)
    }

    @Test func suggestsTagsInATagsCell() {
        #expect(BaseCellCompletion.query(in: "ficcao, #cla", type: .tags) == .tag("cla"))
        #expect(BaseCellCompletion.query(in: "hist", type: .tags) == .tag("hist"))
        #expect(BaseCellCompletion.query(in: "ficcao, ", type: .tags) == nil)
        #expect(BaseCellCompletion.query(in: "#", type: .tags) == nil)
    }

    @Test func completesWhatWasTyped() {
        #expect(BaseCellCompletion.completing("see [[Dun", type: .text, with: "[[Duna]]") == "see [[Duna]]")
        #expect(BaseCellCompletion.completing("[[Duna]], [[Sap", type: .list, with: "[[Sapiens]]") == "[[Duna]], [[Sapiens]]")
        #expect(BaseCellCompletion.completing("ficcao,  #cla", type: .tags, with: "classico") == "ficcao,  classico")
        #expect(BaseCellCompletion.completing("hist", type: .tags, with: "historia") == "historia")
    }

    /// Picking a note whose name or alias has a comma gives a list item that reads back as one link.
    @Test func aPickedLinkWithACommaStaysOneItem() throws {
        let draft = BaseCellCompletion.completing("Ana, [[Smi", type: .list, with: "[[Smith, John|Smith, J.]]")
        #expect(draft == "Ana, [[Smith, John|Smith, J.]]")
        let value = try PropertyType.list.value(from: draft)
        #expect(value == .list([.string("Ana"), .link(BaseLink(target: "Smith, John", display: .text("Smith, J.")))]))
        #expect(value.survivesEditing(forKey: "autores"))
        // Commas outside links still separate the items.
        #expect(try PropertyType.list.value(from: "a, [[b]], c") == .list([.string("a"), .link("b"), .string("c")]))
    }

    @Test func linksToTheNoteByItsShortestTarget() throws {
        let tree = try VaultScanner.scan(sampleVault)
        let resolver = LinkResolver(tree: tree)
        let note = try #require(tree.allFiles.first { $0.kind == .note })
        let target = resolver.linkTarget(for: note)
        #expect(BaseCellCompletion.completion(for: LinkSuggestion(kind: .file(note)), resolver: resolver) == "[[\(target)]]")
        #expect(BaseCellCompletion.completion(for: LinkSuggestion(kind: .alias("Outro", file: note)), resolver: resolver) == "[[\(target)|Outro]]")
        #expect(BaseCellCompletion.completion(for: LinkSuggestion(kind: .tag("livro", count: 2)), resolver: resolver) == "livro")
    }

    @Test func aPickedDateIsTypedAsTheCellReadsIt() {
        inZone("America/Sao_Paulo") {
            let evening = BaseDates.parse("2026-11-01T21:30")!
            #expect(PropertyType.date.editingText(for: evening) == "2026-11-01")
            #expect(PropertyType.dateTime.editingText(for: evening) == "2026-11-01 21:30")
            #expect(PropertyType.dateTime.date(fromEditingText: PropertyType.dateTime.editingText(for: evening)) == evening)
            #expect(PropertyType.date.date(fromEditingText: "soon") == nil)
        }
    }
}
