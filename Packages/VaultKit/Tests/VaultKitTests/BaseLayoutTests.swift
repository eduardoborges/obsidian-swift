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
