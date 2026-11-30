import Foundation
import Testing
@testable import VaultKit

/// The context at the end of `text`, or at its `‸`.
private func context(_ text: String) -> LinkCompletionContext? {
    let marker = text.range(of: "‸")
    let caret = marker.map { NSRange($0, in: text).location } ?? (text as NSString).length
    return LinkCompletion.context(in: text.replacingOccurrences(of: "‸", with: ""), caret: caret)
}

@Suite struct LinkCompletionContextTests {
    @Test func findsTheFileBeingLinked() throws {
        let link = try #require(context("See [[Tre"))
        #expect(link.kind == .file(query: "Tre"))
        #expect(link.range == NSRange(location: 4, length: 5))
        #expect(link.ending == .open)
        #expect(!link.isEmbed)
        #expect(context("[[")?.kind == .file(query: ""))
    }

    @Test func takesInTheBangOfAnEmbed() throws {
        let embed = try #require(context("Foto: ![[foto"))
        #expect(embed.isEmbed)
        #expect(embed.range == NSRange(location: 6, length: 7))
    }

    @Test func readsHeadingsAndBlocks() {
        #expect(context("[[Treino#Sem")?.kind == .heading(target: "Treino", query: "Sem"))
        #expect(context("[[Treino#")?.kind == .heading(target: "Treino", query: ""))
        #expect(context("[[Treino#^ab")?.kind == .block(target: "Treino", query: "ab"))
        #expect(context("[[#Pla")?.kind == .heading(target: "", query: "Pla"))
        #expect(context("[[#^x")?.kind == .block(target: "", query: "x"))
        #expect(context("[[^x")?.kind == .block(target: "", query: "x"))
        #expect(context("[[##pla")?.kind == .vaultHeading(query: "pla"))
        #expect(context("[[^^pla")?.kind == .vaultBlock(query: "pla"))
    }

    @Test func stopsAtAPipeAClosedLinkOrAnotherLine() {
        #expect(context("[[Treino|Aca") == nil)
        #expect(context("[[Treino\\|Aca") == nil)
        #expect(context("[[Treino]] and more") == nil)
        #expect(context("[[Tre\nnext") == nil)
    }

    @Test func staysOutOfCodeAndFrontmatter() {
        #expect(context("```\n[[Tre‸\n```") == nil)
        #expect(context("Run `[[Tre") == nil)
        #expect(context("Run `code` then [[Tre")?.kind == .file(query: "Tre"))
        #expect(context("---\nrelated: [[Tre‸\n---\nBody") == nil)
        #expect(context("---\na: 1\n---\n#ide")?.kind == .tag(query: "ide"))
    }

    @Test func takesInTheClosingBracketsAfterTheCaret() throws {
        let closed = try #require(context("[[Tre‸]] after"))
        #expect(closed.ending == .closed)
        #expect(closed.range == NSRange(location: 0, length: 7))

        // The caret inside an existing link's name: the rest of the name goes too.
        let inside = try #require(context("x [[Ro‸teiro]]"))
        #expect(inside.kind == .file(query: "Ro"))
        #expect(inside.range == NSRange(location: 2, length: 11))

        let aliased = try #require(context("[[Ro‸teiro|o app]]"))
        #expect(aliased.ending == .continued)
        #expect(aliased.range == NSRange(location: 0, length: 9))

        // Words after the caret that no `]]` closes stay.
        let open = try #require(context("[[‸some words"))
        #expect(open.ending == .open)
        #expect(open.range == NSRange(location: 0, length: 2))
    }

    @Test func countsUTF16() throws {
        let link = try #require(context("📓 Diário [[Diá"))
        #expect(link.range == NSRange(location: 10, length: 5))
    }

    @Test func notesATableRow() {
        #expect(context("| a | [[Tre")?.inTable == true)
        #expect(context("a [[Tre")?.inTable == false)
    }

    @Test func findsATagAtTheStartOfAWord() throws {
        let tag = try #require(context("Some #pro"))
        #expect(tag.kind == .tag(query: "pro"))
        #expect(tag.range == NSRange(location: 5, length: 4))
        #expect(context("#pro")?.kind == .tag(query: "pro"))
        #expect(context("Idea #ideia/vi")?.kind == .tag(query: "ideia/vi"))
        #expect(context("Words #pro‸jeto more")?.range == NSRange(location: 6, length: 8))
    }

    @Test func leavesHeadingMarksAndOtherHashesAlone() {
        #expect(context("# ") == nil)
        #expect(context("## Plan") == nil)
        #expect(context("##pro") == nil)
        #expect(context("Some #") == nil)
        #expect(context("a#pro") == nil)
        #expect(context("https://x.com/#frag") == nil)
        #expect(context("Run `#pro") == nil)
        #expect(context("```\n#pro‸\n```") == nil)
    }
}
