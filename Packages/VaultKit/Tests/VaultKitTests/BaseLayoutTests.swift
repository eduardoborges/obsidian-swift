import Foundation
import Testing
@testable import VaultKit

/// The settings of the cards, list and kanban layouts, as Obsidian 1.15 reads them.
@Suite struct BaseLayoutSettingsTests {
    func layout(_ yaml: String) throws -> BaseFile.View.Layout {
        let lines = yaml.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n")
        return try BaseFile.parse("views:\n  - type: cards\n\(lines)\n").views[0].layout
    }

    @Test func readsTheCardSettingsObsidianWrites() throws {
        let layout = try layout("image: note.Cover\nimageFit: contain\nimageAspectRatio: 1.5\ncardSize: 180")
        #expect(layout.image == "Cover")
        #expect(layout.imageFitsInside)
        #expect(layout.imageAspectRatio == 1.5)
        #expect(layout.cardWidth == 180)
        #expect(try self.layout("image: formula.capa").image == "formula.capa")
        #expect(try self.layout("image: file.file").image == "file.file")
    }

    @Test func fallsBackToObsidiansDefaults() throws {
        let layout = try layout("order: [file.name]")
        #expect(layout.image == nil)
        #expect(!layout.imageFitsInside)
        #expect(layout.cardWidth == 200)
        #expect(layout.kanbanColumnWidth == 280)
        #expect(layout.coverAspectRatio(forType: "cards") == 1)
        #expect(layout.coverAspectRatio(forType: "kanban") == 0.5)
        #expect(layout.markers == .bullet)
        #expect(!layout.indentsProperties)
        #expect(layout.listSeparator == ", ")
    }

    @Test func countsOnlyNumbersAboveZero() throws {
        #expect(try layout("cardSize: 0").cardWidth == 200)
        #expect(try layout("cardSize: -10").cardWidth == 200)
        #expect(try layout("cardSize: '300'").cardWidth == 200)
        #expect(try layout("cardSize: true").cardWidth == 200)
        #expect(try layout("columnWidth: 320").kanbanColumnWidth == 320)
        #expect(try layout("imageAspectRatio: 0.75").coverAspectRatio(forType: "kanban") == 0.75)
        // Only `contain` changes the fit.
        #expect(try !layout("imageFit: cover").imageFitsInside)
        #expect(try !layout("imageFit: Contain").imageFitsInside)
    }

    @Test func readsTheListSettings() throws {
        #expect(try layout("markers: number").markers == .number)
        #expect(try layout("markers: none").markers == .none)
        #expect(try layout("markers: dash").markers == .bullet)
        #expect(try layout("indentProperties: true").indentsProperties)
        #expect(try !layout("indentProperties: false").indentsProperties)
        #expect(try layout("separator: ' · '").listSeparator == " · ")
        // An empty separator is falsy to Obsidian, which then uses its own.
        #expect(try layout("separator: ''").listSeparator == ", ")
        #expect(try layout("separator: 5").listSeparator == "5")
    }
}

/// Covers, read from the sample vault, where `Anexos/paisagem.png` is an image and `Anexos/exame.pdf` isn't.
@Suite struct BaseCoverTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func cover(_ value: BaseValue) -> BaseCover? {
        BaseCover.cover(for: value, from: "Leituras/Duna.md", resolver: LinkResolver(tree: tree))
    }

    func image(_ path: String) throws -> BaseCover {
        .file(try #require(tree.allFiles.first { $0.path == path }))
    }

    @Test func showsAnImageInTheVault() throws {
        let paisagem = try image("Anexos/paisagem.png")
        #expect(cover(.link(BaseLink(WikiLink(target: "paisagem.png")))) == paisagem)
        #expect(cover(.file("Anexos/paisagem.png")) == paisagem)
        // Text is a link path, resolved from the card's note.
        #expect(cover(.string("paisagem.png")) == paisagem)
        #expect(cover(.string("Anexos/paisagem.png")) == paisagem)
        #expect(cover(.image("Anexos/paisagem.png")) == paisagem)
    }

    @Test func leavesOutFilesThatArentImages() {
        #expect(cover(.link(BaseLink(WikiLink(target: "exame.pdf")))) == nil)
        #expect(cover(.link(BaseLink(WikiLink(target: "Neuromancer")))) == nil)
        #expect(cover(.file("Leituras/Duna.md")) == nil)
        #expect(cover(.string("nada.png")) == nil)
        #expect(cover(.string("")) == nil)
    }

    @Test func readsAWebAddressOrAColor() {
        #expect(cover(.url("https://example.com/capa.jpg")) == .web(URL(string: "https://example.com/capa.jpg")!))
        #expect(cover(.string("http://example.com/capa")) == .web(URL(string: "http://example.com/capa")!))
        #expect(cover(.string("#3A7D44")) == .color("#3A7D44"))
        #expect(cover(.string("#3a7d44")) == .color("#3a7d44"))
        // Only six hex digits make a color.
        #expect(cover(.string("#fff")) == nil)
        #expect(cover(.string("#3A7D44FF")) == nil)
        #expect(cover(.string("3A7D44")) == nil)
    }

    @Test func takesAListsFirstItem() throws {
        #expect(cover(.list([.string("#000000"), .string("paisagem.png")])) == .color("#000000"))
        #expect(cover(.list([.list([.string("paisagem.png")])])) == (try image("Anexos/paisagem.png")))
        #expect(cover(.list([])) == nil)
        #expect(cover(.number(3)) == nil)
        #expect(cover(.null) == nil)
    }

    @Test func eachRowCarriesItsImageValue() throws {
        let base = try BaseFile.parse("""
            filters: 'file.inFolder("Leituras") && tipo == "livro"'
            formulas:
              capa: 'if(nota >= 5, "paisagem.png", "#3A7D44")'
            views:
              - type: cards
                order: [file.name, autor]
                image: formula.capa
              - type: cards
                order: [file.name]
            """)
        let query = BaseQuery(base: base, basePath: "T.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        let rows = query.table(for: base.views[0]).rows
        #expect(rows.map(\.image) == [.string("#3A7D44"), .string("paisagem.png"), .string("#3A7D44"), .string("#3A7D44"), .string("#3A7D44")])
        // The image isn't a column, so search and summaries don't see it.
        #expect(query.table(for: base.views[0]).columns.map(\.key) == ["file.name", "autor"])
        #expect(query.table(for: base.views[1]).rows.allSatisfy { $0.image == nil })
    }
}

/// `Estante.base` in the sample vault, which the app's snapshots draw as cards, a list and a board.
@Suite struct SampleLayoutTests {
    let tree = try! VaultScanner.scan(sampleVault)

    func view(_ index: Int) throws -> (BaseFile.View, BaseTable) {
        let base = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Estante.base"), encoding: .utf8))
        let query = BaseQuery(base: base, basePath: "Estante.base", records: tree.allFiles.map(BaseRecord.load), resolver: LinkResolver(tree: tree))
        return (base.views[index], query.table(for: base.views[index]))
    }

    @Test func drawsTheBooksAsCardsWithCovers() throws {
        let (view, table) = try view(0)
        #expect(view.type == "cards")
        let covers = table.rows.map { row in
            row.image.flatMap { BaseCover.cover(for: $0, from: row.item.path, resolver: LinkResolver(tree: tree)) }
        }
        let paisagem = try #require(tree.allFiles.first { $0.path == "Anexos/paisagem.png" })
        #expect(table.rows.map(\.item.name) == ["Clean Code", "Duna", "Neuromancer", "O Hobbit", "Sapiens"])
        #expect(covers == [.color("#C2410C"), .file(paisagem), .color("#3A7D44"), .color("#3A7D44"), .color("#C2410C")])
    }

    @Test func listsTheBooksWithTheirValues() throws {
        let (view, table) = try view(1)
        let items = view.layout.listItems(table.rows)
        #expect(view.type == "list")
        #expect(items.map(\.number) == [1, 2, 3, 4, 5])
        #expect(items.map { $0.cells.map { table.columns[$0].key } }.allSatisfy { $0 == ["file.name", "autor", "paginas"] })
    }

    @Test func putsTheBooksOnABoardByRating() throws {
        let (view, table) = try view(2)
        let board = BaseKanban(table: table, view: view)
        #expect(board.grouping == .property("nota"))
        #expect(board.columns.map { "\($0.id): \($0.rows.map(\.item.name).joined(separator: ", "))" }
            == [": Clean Code", "5: Duna", "4: O Hobbit, Sapiens", "3: Neuromancer"])
    }
}
