import Foundation
import Testing
@testable import VaultKit

/// How the editor's table shares out its width, and where its cells' text can wrap.
@Suite struct TableLayoutTests {
    let narrowest: [CGFloat] = [100, 60, 80]
    let widest: [CGFloat] = [300, 60, 200]

    @Test func givesEachColumnItsFullWidthWhenTheyFit() {
        #expect(TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 720) == [300, 60, 200])
        #expect(TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 560) == [300, 60, 200])
    }

    /// Short of room, the columns that want more width give up their share of what's missing, and none goes under
    /// its longest word.
    @Test func wrapsTheWidestColumnsFirstWhenShortOfRoom() {
        let widths = TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 400)
        #expect(widths.reduce(0, +) <= 400)
        #expect(widths[1] == 60)
        for column in widths.indices {
            #expect(widths[column] >= narrowest[column])
            #expect(widths[column] <= widest[column])
        }
        #expect(widths[0] - narrowest[0] > widths[2] - narrowest[2])
    }

    /// As in Obsidian, a table that doesn't fit even with every column at its longest word keeps them at that width
    /// and scrolls sideways, rather than breaking words.
    @Test func keepsEveryColumnAtItsLongestWordWhenEvenThatIsTooWide() {
        let widths = TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 200)
        #expect(widths == [100, 60, 80])
        #expect(widths.reduce(0, +) > 200)
    }

    /// Text measures in fractions of a point. Rounding a column down would leave its longest word a fraction short.
    @Test func neverRoundsAColumnBelowItsLongestWord() {
        let narrowest: [CGFloat] = [90.4, 70.7]
        let widest: [CGFloat] = [200.2, 70.7]
        #expect(TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 100) == [91, 71])
        let shared = TableLayout.columnWidths(narrowest: narrowest, widest: widest, fitting: 200)
        #expect(shared[0] >= 91 && shared[1] >= 71)
        #expect(shared.reduce(0, +) <= 200)
        // A column whose text is narrower than its longest word allows still gets that word's width.
        #expect(TableLayout.columnWidths(narrowest: [50], widest: [40], fitting: 720) == [50])
    }

    private func pieces(_ text: String) -> [String] {
        TableLayout.unbreakablePieces(of: text).map { (text as NSString).substring(with: $0) }
    }

    @Test func breaksTextWhereALineCanWrap() {
        #expect(pieces("Corrida longa no parque") == ["Corrida", "longa", "no", "parque"])
        #expect(pieces("  Musculação  ") == ["Musculação"])
        #expect(pieces("Penguin-Companhia") == ["Penguin-", "Companhia"])
        #expect(pieces("https://livraria.exemplo.com.br/grande-sertao") == ["https://", "livraria.exemplo.com.br/", "grande-", "sertao"])
        #expect(pieces("") == [])
        #expect(pieces("   ") == [])
    }

    /// Japanese and Chinese wrap between characters, so a cell of them doesn't count as one long word.
    @Test func breaksBetweenCJKCharacters() {
        #expect(pieces("日本語の本") == ["日", "本", "語", "の", "本"])
    }

    /// A no-break space and a number's punctuation hold text together.
    @Test func keepsTogetherWhatCantWrap() {
        #expect(pieces("R$\u{00A0}1.234,56") == ["R$\u{00A0}1.234,56"])
        #expect(pieces("2026-11-01") == ["2026-11-01"])
    }
}

/// Whether a scroll over a wide table moves the table sideways or the note.
@Suite struct ScrollAxisLatchTests {
    /// Where each event goes, in order: true for the table, false for the note.
    private func route(_ events: [(ScrollAxisLatch.Step, CGFloat, CGFloat)], canScrollSideways: Bool = true) -> [Bool] {
        var latch = ScrollAxisLatch()
        return events.map { step, deltaX, deltaY in
            latch.scrollsSideways(step, deltaX: deltaX, deltaY: deltaY, canScrollSideways: canScrollSideways)
        }
    }

    /// Drifting up or down later in a sideways swipe, momentum included, still scrolls the table, and the other
    /// way round.
    @Test func keepsASwipesDirectionThroughItsMomentum() {
        let routed = route([
            (.gestureStart, -6, 1), (.gestureChanged, -1, 8), (.gestureEnded, 0, 0),
            (.momentumStart, 0, 3), (.momentumChanged, 0, 3), (.momentumEnded, 0, 0),
            (.gestureStart, 2, -9), (.gestureChanged, -12, 0), (.gestureEnded, 0, 0),
        ])
        #expect(routed == [true, true, true, true, true, true, false, false, false])
    }

    /// Events of a swipe that didn't start here, as one that began over the text and moved onto the table, scroll
    /// the note, even right after a sideways swipe.
    @Test func sendsAStraySwipeToTheNote() {
        #expect(route([
            (.gestureStart, -6, 0), (.gestureEnded, 0, 0), (.gestureChanged, -8, 0), (.gestureChanged, -8, 0),
        ]) == [true, true, false, false])
        #expect(route([
            (.gestureStart, -6, 0), (.gestureEnded, 0, 0), (.momentumStart, -4, 0), (.momentumEnded, 0, 0),
            (.momentumChanged, -3, 0),
        ]) == [true, true, true, true, false])
        #expect(route([(.wheel, -10, 0), (.momentumChanged, -3, 0)]) == [true, false])
    }

    /// Resting a finger on the trackpad, before a swipe or to stop one, changes nothing.
    @Test func letsATouchThrough() {
        #expect(route([
            (.touch, 0, 0), (.gestureStart, -6, 0), (.gestureEnded, 0, 0), (.momentumStart, -4, 0),
            (.touch, 0, 0), (.momentumEnded, 0, 0),
        ]) == [false, true, true, true, false, true])
    }

    @Test func decidesEachWheelStepOnItsOwn() {
        #expect(route([(.wheel, 0, -10), (.wheel, -10, 0), (.wheel, 0, 10)]) == [false, true, false])
    }

    /// A swipe that starts with no clear direction goes to the note.
    @Test func sendsATieToTheNote() {
        #expect(route([(.gestureStart, 0, 0), (.wheel, 4, -4)]) == [false, false])
    }

    @Test func sendsEverythingToTheNoteWhenTheTableFits() {
        let routed = route([(.gestureStart, -20, 0), (.gestureChanged, -20, 0), (.wheel, -20, 0)], canScrollSideways: false)
        #expect(routed == [false, false, false])
    }
}
