import Foundation
import Testing
@testable import VaultKit

@Suite struct ViewLinkRewriterTests {
    private func rewriter(in vault: TemporaryVault, renaming oldName: String, to newName: String) throws -> ViewLinkRewriter {
        ViewLinkRewriter(base: try vault.item("Leituras.base"), renaming: oldName, to: newName, resolver: LinkResolver(tree: try vault.tree()))
    }

    private func makeVault() throws -> TemporaryVault {
        try TemporaryVault([
            "Leituras.base": "views:\n  - type: table\n    name: Na fila\n",
            "Leituras.md": "# Na fila\n",
            "Outra.base": "views:\n  - type: table\n    name: Na fila\n",
            "Painel.md": "",
        ])
    }

    @Test func renamesTheViewInEveryKindOfLinkToTheBase() throws {
        let vault = try makeVault()
        let text = """
        ![[Leituras.base#Na fila]]
        Veja [[Leituras.base#na fila|a fila]], [[Leituras.base#Na  fila!]] e [[Leituras.base]].
        | a | [[Leituras.base#Na fila\\|fila]] |
        [fila](Leituras.base#Na%20fila) e ![fila](<Leituras.base#Na fila>)

        """
        let rewrite = try #require(try rewriter(in: vault, renaming: "Na fila", to: "Pendentes").rewrite(text, notePath: "Painel.md"))
        #expect(rewrite.text == """
        ![[Leituras.base#Pendentes]]
        Veja [[Leituras.base#Pendentes|a fila]], [[Leituras.base#Pendentes]] e [[Leituras.base]].
        | a | [[Leituras.base#Pendentes\\|fila]] |
        [fila](Leituras.base#Pendentes) e ![fila](<Leituras.base#Pendentes>)

        """)
        #expect(rewrite.linkCount == 6)
        #expect(TextEdit.applying(rewrite.edits, to: text) == rewrite.text)
    }

    @Test func leavesLinksToOtherFilesViewsAndCodeAlone() throws {
        let vault = try makeVault()
        let text = """
        [[Leituras#Na fila]] ![[Outra.base#Na fila]] ![[Leituras.base#Todos]] ![[Leituras.base#Na-fila]]
        `![[Leituras.base#Na fila]]`

        """
        #expect(try rewriter(in: vault, renaming: "Na fila", to: "Pendentes").rewrite(text, notePath: "Painel.md") == nil)
    }

    @Test func writesTheNameAsALinkCanHoldIt() throws {
        let vault = try makeVault()
        let rewriter = try rewriter(in: vault, renaming: "Na fila", to: "Fila: [[hoje]] #1 | ^a")
        #expect(rewriter.subpath == "Fila hoje 1 a")
        let rewrite = try #require(rewriter.rewrite("![[Leituras.base#Na fila]] [x](Leituras.base#Na%20fila)", notePath: "Painel.md"))
        #expect(rewrite.text == "![[Leituras.base#Fila hoje 1 a]] [x](Leituras.base#Fila%20hoje%201%20a)")
        // A name with nothing a link can hold leaves the links as they are.
        #expect(try self.rewriter(in: vault, renaming: "Na fila", to: "##").rewrite("![[Leituras.base#Na fila]]", notePath: "Painel.md") == nil)
    }

    @Test func escapesTheNameInAQuotedProperty() throws {
        let vault = try makeVault()
        let text = """
        ---
        fila: "[[Leituras.base#Na fila|fila]]"
        outra: '[[Leituras.base#Na fila]]'
        lista:
          - [[Leituras.base#Na fila]]
        ---
        Texto.

        """
        let rewrite = try #require(try rewriter(in: vault, renaming: "Na fila", to: #"Fila "A" d'água"#).rewrite(text, notePath: "Painel.md"))
        #expect(rewrite.text == """
        ---
        fila: "[[Leituras.base#Fila \\"A\\" d'água|fila]]"
        outra: '[[Leituras.base#Fila "A" d''água]]'
        lista:
          - [[Leituras.base#Fila "A" d'água]]
        ---
        Texto.

        """)
        #expect(rewrite.linkCount == 3)
    }

    @Test func tellsWhichIndexedLinksNameTheView() throws {
        let vault = try makeVault()
        let rewriter = try rewriter(in: vault, renaming: "Na fila", to: "Pendentes")
        let links = NoteMetadata(text: "![[Leituras.base#Na fila]] [[Leituras#Na fila]] [x](Leituras.base#na%20FILA)\n").links
        #expect(links.map { rewriter.names($0, from: "Painel.md") } == [true, false, true])
    }

    @Test func comparesASubpathWithAViewNameAsObsidianDoes() {
        #expect(ViewLinkRewriter.names("na  fila!", view: "Na fila"))
        #expect(!ViewLinkRewriter.names("Na-fila", view: "Na fila"))
    }

    @Test func findsTheOneViewARenameChanged() throws {
        let before = try BaseFile.parse("views:\n  - type: table\n    name: Todos\n  - type: table\n    name: Na fila\n")
        let renamed = try BaseFile.parse("views:\n  - type: table\n    name: Todos\n  - type: table\n    name: Pendentes\n")
        let moved = try BaseFile.parse("views:\n  - type: table\n    name: Na fila\n  - type: table\n    name: Todos\n")
        let added = try BaseFile.parse("views:\n  - type: table\n    name: Todos\n  - type: table\n    name: Pendentes\n  - type: table\n    name: Na fila\n")
        let view = try #require(before.renamedView(in: renamed))
        #expect(view.old == "Na fila" && view.new == "Pendentes")
        #expect(before.renamedView(in: before) == nil)
        #expect(before.renamedView(in: moved) == nil)
        #expect(before.renamedView(in: added) == nil)
    }
}
