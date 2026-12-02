import Foundation
import Testing
@testable import VaultKit

/// The cards, list and kanban settings, written as Obsidian 1.15's Configure view menu writes them: each key line by
/// line, the rest of the file as it was.
@Suite struct BaseLayoutWriterTests {
    let source = """
        # Livros
        views:
          - type: cards
            name: Capas # com capa
            order:
              - file.name
              - autor
            image: formula.capa
          - type: list
            name: Lista
            order:
              - file.name
              - autor
          - type: kanban
            name: Quadro
            groupBy:
              property: nota
              direction: DESC

        """

    func replacing(_ old: String, with new: String, in text: String? = nil) -> String {
        let text = text ?? source
        #expect(text.components(separatedBy: old).count == 2, "\(old) isn't there once")
        return text.replacingOccurrences(of: old, with: new)
    }

    func layout(_ text: String, view: Int) throws -> BaseFile.View.Layout {
        try BaseFile.parse(text).views[view].layout
    }

    /// A slider writes its number, the default too, after the view's last key.
    @Test func writesTheCardSize() throws {
        let sized = try BaseFileWriter.setting(.cardSize(300), inView: 0, of: source)
        #expect(sized == replacing("    image: formula.capa\n", with: "    image: formula.capa\n    cardSize: 300\n"))
        #expect(try layout(sized, view: 0).cardWidth == 300)
        let resized = try BaseFileWriter.setting(.cardSize(200), inView: 0, of: sized)
        #expect(resized == replacing("    cardSize: 300\n", with: "    cardSize: 200\n", in: sized))
    }

    /// The slider only gives values in its range, on its steps.
    @Test func keepsSlidersToTheirRangeAndSteps() throws {
        #expect(try layout(BaseFileWriter.setting(.cardSize(333), inView: 0, of: source), view: 0).cardSize == 330)
        #expect(try layout(BaseFileWriter.setting(.cardSize(5000), inView: 0, of: source), view: 0).cardSize == 800)
        #expect(try layout(BaseFileWriter.setting(.cardSize(10), inView: 0, of: source), view: 0).cardSize == 50)
        #expect(try layout(BaseFileWriter.setting(.columnWidth(100), inView: 2, of: source), view: 2).columnWidth == 200)
        #expect(BaseFile.View.Layout.imageAspectRatioSlider.snapped(0.333) == 0.35)
        #expect(BaseFile.View.Layout.imageAspectRatioSlider.snapped(3) == 2.5)
    }

    @Test func writesTheColumnWidth() throws {
        let widened = try BaseFileWriter.setting(.columnWidth(320), inView: 2, of: source)
        #expect(widened == replacing("      direction: DESC\n", with: "      direction: DESC\n    columnWidth: 320\n"))
        #expect(try layout(widened, view: 2).kanbanColumnWidth == 320)
    }

    /// A ratio is a decimal, or a whole number when it is one, as JavaScript writes numbers.
    @Test func writesTheImageAspectRatio() throws {
        let ratio = try BaseFileWriter.setting(.imageAspectRatio(0.3), inView: 0, of: source)
        #expect(ratio == replacing("    image: formula.capa\n", with: "    image: formula.capa\n    imageAspectRatio: 0.3\n"))
        #expect(try layout(ratio, view: 0).imageAspectRatio == 0.3)
        let square = try BaseFileWriter.setting(.imageAspectRatio(1), inView: 0, of: ratio)
        #expect(square == replacing("    imageAspectRatio: 0.3\n", with: "    imageAspectRatio: 1\n", in: ratio))
        #expect(try layout(square, view: 0).coverAspectRatio(forType: "cards") == 1)
    }

    /// The image property goes in as Obsidian's property id, and no cover takes the key out, comments around it kept.
    @Test func writesTheImageProperty() throws {
        let cover = try BaseFileWriter.setting(.image("cover"), inView: 0, of: source)
        #expect(cover == replacing("    image: formula.capa\n", with: "    image: note.cover\n"))
        #expect(try layout(cover, view: 0).image == "cover")
        #expect(try BaseFileWriter.setting(.image("file.file"), inView: 0, of: source)
            == replacing("    image: formula.capa\n", with: "    image: file.file\n"))
        #expect(try BaseFileWriter.setting(.image("note.capa"), inView: 1, of: source)
            == replacing("      - autor\n  - type: kanban", with: "      - autor\n    image: note.capa\n  - type: kanban"))
        #expect(try BaseFileWriter.setting(.image(nil), inView: 0, of: source) == replacing("    image: formula.capa\n", with: ""))
        #expect(try BaseFileWriter.setting(.image(nil), inView: 1, of: source) == source)
    }

    /// Contain writes `imageFit`, and Cover, Obsidian's empty choice, takes it out.
    @Test func writesTheImageFit() throws {
        let contained = try BaseFileWriter.setting(.imageFitsInside(true), inView: 0, of: source)
        #expect(contained == replacing("    image: formula.capa\n", with: "    image: formula.capa\n    imageFit: contain\n"))
        #expect(try layout(contained, view: 0).imageFitsInside)
        #expect(try BaseFileWriter.setting(.imageFitsInside(false), inView: 0, of: contained) == source)
    }

    /// Bullet has no empty choice in Obsidian's menu, so it's written like the others.
    @Test func writesTheMarkers() throws {
        let numbered = try BaseFileWriter.setting(.markers(.number), inView: 1, of: source)
        #expect(numbered == replacing("      - autor\n  - type: kanban", with: "      - autor\n    markers: number\n  - type: kanban"))
        #expect(try layout(numbered, view: 1).markers == .number)
        let bullets = try BaseFileWriter.setting(.markers(.bullet), inView: 1, of: numbered)
        #expect(bullets == replacing("    markers: number\n", with: "    markers: bullet\n", in: numbered))
        #expect(try layout(bullets, view: 1).markers == .bullet)
    }

    /// The toggle writes `false` too, rather than taking the key out.
    @Test func writesIndentProperties() throws {
        let indented = try BaseFileWriter.setting(.indentsProperties(true), inView: 1, of: source)
        #expect(indented == replacing("      - autor\n  - type: kanban", with: "      - autor\n    indentProperties: true\n  - type: kanban"))
        #expect(try layout(indented, view: 1).indentsProperties)
        let flat = try BaseFileWriter.setting(.indentsProperties(false), inView: 1, of: indented)
        #expect(flat == replacing("    indentProperties: true\n", with: "    indentProperties: false\n", in: indented))
        #expect(try !layout(flat, view: 1).indentsProperties)
    }

    /// The separator is written as typed, quoted when its spaces need it. An empty one stays, and the list goes back
    /// to its comma.
    @Test func writesTheSeparator() throws {
        let piped = try BaseFileWriter.setting(.separator(" | "), inView: 1, of: source)
        #expect(piped == replacing("      - autor\n  - type: kanban", with: "      - autor\n    separator: ' | '\n  - type: kanban"))
        #expect(try layout(piped, view: 1).listSeparator == " | ")
        let dotted = try BaseFileWriter.setting(.separator("·"), inView: 1, of: piped)
        #expect(dotted == replacing("    separator: ' | '\n", with: "    separator: '·'\n", in: piped))
        let empty = try BaseFileWriter.setting(.separator(""), inView: 1, of: piped)
        #expect(empty == replacing("    separator: ' | '\n", with: "    separator: ''\n", in: piped))
        #expect(try layout(empty, view: 1).listSeparator == ", ")
    }

    /// The preview while a slider moves shows what the file reads once the value is written.
    @Test func previewsWhatTheFileReads() throws {
        let settings: [BaseFile.View.Layout.Setting] = [
            .cardSize(333), .columnWidth(1000), .imageAspectRatio(0.333), .image("note.capa"), .image(nil),
            .imageFitsInside(true), .markers(.none), .indentsProperties(true), .separator(" | "), .separator(""),
        ]
        for setting in settings {
            for view in 0..<3 {
                let written = try BaseFileWriter.setting(setting, inView: view, of: source)
                #expect(try layout(source, view: view).applying(setting) == layout(written, view: view), "\(setting) in view \(view)")
            }
        }
    }

    @Test func refusesAViewThatIsNotThere() {
        #expect(throws: BaseError.self) { try BaseFileWriter.setting(.cardSize(300), inView: 3, of: source) }
        #expect(throws: BaseError.self) { try BaseFileWriter.setting(.imageFitsInside(false), inView: 3, of: source) }
    }
}
