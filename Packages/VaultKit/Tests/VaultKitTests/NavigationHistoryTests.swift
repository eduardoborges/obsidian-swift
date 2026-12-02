import Foundation
import Testing
@testable import VaultKit

@Suite struct NavigationHistoryTests {
    private typealias Entry = NavigationHistory.Entry

    private func history(visiting paths: String...) -> NavigationHistory {
        var history = NavigationHistory()
        for path in paths {
            history.visit(Entry(path: path))
        }
        return history
    }

    @Test func startsWithNowhereToGo() {
        var history = NavigationHistory()
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)
        #expect(history.goBack() == nil)
        #expect(history.goForward() == nil)

        history.visit(Entry(path: "A.md"))
        #expect(history.current == Entry(path: "A.md"))
        #expect(!history.canGoBack)
    }

    @Test func followsAFileOrFolderThatMoved() {
        var history = history(visiting: "Áreas/Saúde/Treino.md", "Bem-vindo.md", "Áreas/Saúde/Dieta.md", "Áreas/Saúdeiro.md")
        _ = history.goBack()
        history.follow(FileMove(source: "Áreas/Saúde", destination: "Corpo"))
        #expect(history.back.map(\.path) == ["Corpo/Treino.md", "Bem-vindo.md"])
        #expect(history.current?.path == "Corpo/Dieta.md")
        // A file whose name only starts like the folder's stays.
        #expect(history.forward.map(\.path) == ["Áreas/Saúdeiro.md"])
    }

    @Test func goesBackAndForwardInOrder() {
        var history = history(visiting: "A.md", "B.md", "C.md")
        #expect(history.goBack()?.path == "B.md")
        #expect(history.goBack()?.path == "A.md")
        #expect(history.goBack() == nil)
        #expect(history.current?.path == "A.md")
        #expect(!history.canGoBack)
        #expect(history.canGoForward)

        #expect(history.goForward()?.path == "B.md")
        #expect(history.goForward()?.path == "C.md")
        #expect(history.goForward() == nil)
        #expect(history.back.map(\.path) == ["A.md", "B.md"])
    }

    @Test func goingSomewhereNewDropsTheEntriesAhead() {
        var history = history(visiting: "A.md", "B.md", "C.md")
        _ = history.goBack()
        _ = history.goBack()
        history.visit(Entry(path: "D.md"))
        #expect(!history.canGoForward)
        #expect(history.back.map(\.path) == ["A.md"])
        #expect(history.current?.path == "D.md")
    }

    @Test func openingTheCurrentEntryAgainRecordsNothing() {
        var history = history(visiting: "A.md", "B.md")
        _ = history.goBack()
        history.visit(Entry(path: "A.md"))
        // B is still ahead: nothing new was opened.
        #expect(history.forward.map(\.path) == ["B.md"])
        #expect(!history.canGoBack)
    }

    @Test func goesBackToTheFileLeftForAFolder() {
        var history = history(visiting: "A.md", "B.md")
        history.leave()
        #expect(history.current == nil)
        #expect(history.goBack()?.path == "B.md")
        #expect(history.goBack()?.path == "A.md")
        #expect(history.forward.map(\.path) == ["B.md"])

        // With one file opened, Back still leads back to it.
        var single = self.history(visiting: "A.md")
        single.leave()
        single.leave()
        #expect(single.canGoBack)
        #expect(single.goBack()?.path == "A.md")
    }

    @Test func openingTheFileLeftAgainRecordsNothing() {
        var history = history(visiting: "A.md", "B.md")
        history.leave()
        history.visit(Entry(path: "B.md"))
        #expect(history.current?.path == "B.md")
        #expect(history.back.map(\.path) == ["A.md"])

        history.leave()
        history.visit(Entry(path: "C.md"))
        #expect(history.back.map(\.path) == ["A.md", "B.md"])
    }

    @Test func eachAnchorInAFileIsAnEntry() {
        var history = history(visiting: "A.md")
        history.visit(Entry(path: "A.md", subpath: .headings(["Plan"])))
        history.visit(Entry(path: "A.md", subpath: .block("summary")))
        #expect(history.goBack() == Entry(path: "A.md", subpath: .headings(["Plan"])))
        #expect(history.goBack() == Entry(path: "A.md"))
    }

    /// Each entry keeps where the window was in its note when it left, to bring back on Back and Forward, as Obsidian
    /// keeps a scroll and cursor in each entry.
    @Test func eachEntryKeepsWhereTheWindowLeftIt() {
        let inA = NotePlace(topLine: 12.5, selection: NotePlace.Selection(from: .init(line: 14, column: 3), to: .init(line: 14, column: 3)))
        let inB = NotePlace(topLine: 3)
        var history = history(visiting: "A.md")
        history.remember(inA)
        history.visit(Entry(path: "B.md"))
        #expect(history.current?.place == nil)

        history.remember(inB)
        #expect(history.goBack()?.place == inA)
        #expect(history.forward.last?.place == inB)
        let scrolled = NotePlace(topLine: 40)
        history.remember(scrolled)
        #expect(history.goForward()?.place == inB)
        #expect(history.back.last?.place == scrolled)
    }

    /// A place doesn't make an entry new, so opening the current entry again still records nothing.
    @Test func aPlaceDoesntTellEntriesApart() {
        var history = history(visiting: "A.md", "B.md")
        history.remember(NotePlace(topLine: 8))
        history.visit(Entry(path: "B.md"))
        #expect(history.back.map(\.path) == ["A.md"])
        #expect(history.current?.place == NotePlace(topLine: 8))

        // Back to the file left for a folder, which keeps its place for when the window leaves it again.
        history.leave()
        history.visit(Entry(path: "B.md"))
        #expect(history.back.map(\.path) == ["A.md"])
        #expect(history.current?.place == NotePlace(topLine: 8))
    }

    @Test func aPlaceLastsThroughLeavingAndAMove() {
        var history = history(visiting: "Áreas/Treino.md")
        history.remember(NotePlace(topLine: 5))
        history.leave()
        history.follow(FileMove(source: "Áreas", destination: "Corpo"))
        #expect(history.goBack() == Entry(path: "Corpo/Treino.md"))
        #expect(history.current?.place == NotePlace(topLine: 5))
    }

    @Test func skipsEntriesThatAreGone() {
        var history = history(visiting: "A.md", "Deleted.md", "C.md", "Also deleted.md", "E.md")
        let isAvailable = { (entry: Entry) in !entry.path.contains("eleted") }

        #expect(history.goBack(where: isAvailable)?.path == "C.md")
        #expect(history.back.map(\.path) == ["A.md", "Deleted.md"])
        #expect(history.forward.map(\.path) == ["E.md"])
        #expect(history.goBack(where: isAvailable)?.path == "A.md")
        #expect(history.forward.map(\.path) == ["E.md", "C.md"])
    }

    @Test func leavesTheHistoryAloneWhenNothingIsAvailable() {
        var history = history(visiting: "Deleted.md", "B.md")
        let before = history
        #expect(history.goBack { $0.path != "Deleted.md" } == nil)
        #expect(history == before)
    }

    @Test func keepsTheMostRecentEntries() {
        var history = NavigationHistory()
        for index in 0..<(NavigationHistory.limit + 20) {
            history.visit(Entry(path: "\(index).md"))
        }
        #expect(history.back.count == NavigationHistory.limit)
        #expect(history.back.first?.path == "19.md")
        #expect(history.back.last?.path == "\(NavigationHistory.limit + 18).md")
    }
}
