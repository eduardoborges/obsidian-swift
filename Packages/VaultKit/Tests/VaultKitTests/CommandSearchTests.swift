import Testing
@testable import VaultKit

@Suite struct CommandSearchTests {
    private let commands = [
        PaletteCommand(title: "File › New Note", isEnabled: true),
        PaletteCommand(title: "File › Quick Open…", isEnabled: true),
        PaletteCommand(title: "Edit › Undo", isEnabled: false),
        PaletteCommand(title: "Format › Bold", isEnabled: true),
        PaletteCommand(title: "Format › Heading › Heading 1", isEnabled: true),
        PaletteCommand(title: "View › Reading View", isEnabled: true),
        PaletteCommand(title: "Window › Minimize", isEnabled: true),
    ]

    private func titles(_ query: String, recent: [String] = []) -> [String] {
        CommandSearch.rank(commands, for: query, recent: recent).map { commands[$0.index].title }
    }

    @Test func listsEveryCommandInMenuOrderWithTheDisabledOnesLast() {
        #expect(titles("") == [
            "File › New Note", "File › Quick Open…", "Format › Bold", "Format › Heading › Heading 1",
            "View › Reading View", "Window › Minimize", "Edit › Undo",
        ])
    }

    @Test func putsTheCommandsUsedLatelyFirst() {
        let recent = ["View › Reading View", "Format › Bold", "Gone › Command"]
        #expect(titles("", recent: recent).prefix(3) == ["View › Reading View", "Format › Bold", "File › New Note"])
    }

    @Test func findsCommandsFromAFewLettersOfTheirPath() {
        #expect(titles("bold") == ["Format › Bold"])
        #expect(titles("fb").first == "Format › Bold")
        #expect(titles("h1") == ["Format › Heading › Heading 1"])
        #expect(titles("zzz").isEmpty)
    }

    @Test func breaksTiesWithTheCommandsUsedLately() {
        let same = [PaletteCommand(title: "Edit › Find", isEnabled: true), PaletteCommand(title: "PDF › Find", isEnabled: true)]
        #expect(CommandSearch.rank(same, for: "find", recent: []).map(\.index) == [0, 1])
        #expect(CommandSearch.rank(same, for: "find", recent: ["PDF › Find"]).map(\.index) == [1, 0])
    }

    @Test func keepsTheDisabledOnesAfterTheOthersWhenTyping() {
        let ranked = titles("o")
        #expect(ranked.last == "Edit › Undo")
    }

    @Test func boldsTheLettersThatMatched() {
        let match = CommandSearch.rank(commands, for: "bold", recent: []).first
        #expect(match?.highlights == [9, 10, 11, 12])
    }

    @Test func keepsTheLatestCommandsFirst() {
        var recent = RecentCommands()
        recent.add("A")
        recent.add("B")
        recent.add("A")
        #expect(recent.titles == ["A", "B"])
        for index in 0..<30 {
            recent.add("C\(index)")
        }
        #expect(recent.titles.count == RecentCommands.limit)
        #expect(recent.titles.first == "C29")
    }
}
