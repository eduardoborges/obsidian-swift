import Foundation
import Testing
@testable import VaultKit

@Suite struct SearchTests {
    private func item(_ path: String) -> VaultItem {
        let kind: VaultItem.Kind = path.hasSuffix(".md") ? .note : path.hasSuffix(".base") ? .base : .attachment
        return VaultItem(url: URL(filePath: "/vault/\(path)"), path: path, kind: kind, children: nil)
    }

    private func search(_ query: String, _ notes: [String: String], attachments: [String] = []) throws -> SearchResults {
        let documents = notes.map { SearchDocument(item: item($0.key), text: $0.value) }
            + attachments.map { SearchDocument(item: item($0), text: "") }
        return try VaultSearch.run(SearchQuery(parsing: query), in: documents)
    }

    /// The paths of every file found, by name and by content, sorted.
    private func paths(_ query: String, _ notes: [String: String]) throws -> [String] {
        let results = try search(query, notes)
        return (results.nameMatches + results.contentMatches).map(\.item.path).sorted()
    }

    /// The zero-based lines found in the only file that matches.
    private func lines(_ query: String, _ text: String) throws -> [Int] {
        let results = try search(query, ["Note.md": text])
        return (results.nameMatches + results.contentMatches).first?.lines.map(\.line) ?? []
    }

    private func highlighted(_ line: SearchLine) -> [String] {
        line.highlights.map { String(line.text[$0]) }
    }

    // MARK: Words, phrases, OR and exclusion

    @Test func everyWordMatchesSomewhereInTheFileIgnoringCase() throws {
        let notes = ["a.md": "Meeting notes\nWe talked about WORK.", "b.md": "meeting only", "c.md": "work only"]
        #expect(try paths("meeting work", notes) == ["a.md"])
        #expect(try paths("MEETING", notes) == ["a.md", "b.md"])
    }

    @Test func aWordMatchesTheNameOrTheText() throws {
        let notes = ["Meeting.md": "about work", "Other.md": "about work"]
        let results = try search("meeting work", notes)
        #expect(results.nameMatches.isEmpty)
        #expect(results.contentMatches.map(\.item.path) == ["Meeting.md"])
        #expect(try search("meeting", notes).nameMatches.map(\.item.path) == ["Meeting.md"])
    }

    @Test func aWordMatchesTheFoldersANoteIsIn() throws {
        let notes = ["Pessoal/Saúde/Treino.md": "pernas", "Pessoal/Outro.md": "nada", "Saude.md": ""]
        let results = try search("saude", notes, attachments: ["Pessoal/Saúde/exame.pdf"])
        #expect(results.nameMatches.map(\.item.path) == ["Saude.md", "Pessoal/Saúde/Treino.md"])
        #expect(results.contentMatches.isEmpty)
        #expect(try paths("pessoal treino", notes) == ["Pessoal/Saúde/Treino.md"])
        // A note's extension isn't part of its path here.
        #expect(try search("md", ["Note.md": "text"]).isEmpty)
    }

    @Test func aPhraseMatchesAsWritten() throws {
        let notes = ["a.md": "Star Wars", "b.md": "wars and stars"]
        #expect(try paths("\"star wars\"", notes) == ["a.md"])
    }

    @Test func orAndParentheses() throws {
        let notes = [
            "a.md": "meeting at work, personal",
            "b.md": "meeting at the meetup, personal",
            "c.md": "meeting at work",
            "d.md": "meetup, personal",
        ]
        #expect(try paths("meeting (work OR meetup) personal", notes) == ["a.md", "b.md"])
        #expect(try paths("meeting work OR meetup personal", notes) == ["a.md", "b.md", "c.md", "d.md"])
    }

    @Test func aHyphenLeavesFilesOut() throws {
        let notes = ["a.md": "meeting", "b.md": "meeting at work", "c.md": "meeting at work, meetup", "d.md": "meeting, meetup"]
        #expect(try paths("meeting -work", notes) == ["a.md", "d.md"])
        #expect(try paths("meeting -work -meetup", notes) == ["a.md"])
        #expect(try paths("meeting -(work meetup)", notes) == ["a.md", "b.md", "d.md"])
    }

    @Test func aFileMatchesByNameOnlyThroughANameTerm() throws {
        let excluded = try search("-foo", ["a.md": "bar", "b.md": "foo"])
        // A note that lacks the word matches, but not by its name.
        #expect(excluded.nameMatches.isEmpty)
        #expect(excluded.contentMatches.map(\.item.path) == ["a.md"])

        let named = try search("Plan -work", ["Plan.md": "text", "Other.md": "Plan", "Plan B.md": "work"])
        #expect(named.nameMatches.map(\.item.path) == ["Plan.md"])
        #expect(named.contentMatches.map(\.item.path) == ["Other.md"])
    }

    // MARK: Operators

    @Test func fileAndPathLookAtTheFileNotItsText() throws {
        let results = try search("file:.png", ["Projetos/Plano.md": "a photo.png"], attachments: ["Anexos/foto.png"])
        #expect(results.nameMatches.map(\.item.path) == ["Anexos/foto.png"])
        #expect(results.contentMatches.isEmpty)

        let notes = ["Projetos/Plano.md": "texto", "Plano B.md": "Projetos"]
        #expect(try paths("path:Projetos", notes) == ["Projetos/Plano.md"])
        #expect(try paths("path:\"Projetos/Pla\"", notes) == ["Projetos/Plano.md"])
        #expect(try paths("file:md", notes) == ["Plano B.md", "Projetos/Plano.md"])
        #expect(try paths("content:Projetos", notes) == ["Plano B.md"])
        #expect(try paths("content:Plano", notes).isEmpty)
    }

    @Test func otherFilesAreFoundByName() throws {
        let results = try search("foto", [:], attachments: ["Anexos/foto.png", "Leituras.base"])
        #expect(results.nameMatches.map(\.item.path) == ["Anexos/foto.png"])
        #expect(try search("leituras", [:], attachments: ["Leituras.base"]).nameMatches.map(\.item.path) == ["Leituras.base"])
    }

    /// Obsidian searches only the text of notes, so other files have no text that could lack a word or a tag.
    @Test func otherFilesMatchOnlyByName() throws {
        let attachments = ["Anexos/foto.png", "Leituras.base"]
        for query in ["-tag:#x", "-[status]", "line:(-x)", "section:(-x)", "-foto"] {
            let results = try search(query, ["a.md": "body"], attachments: attachments)
            #expect(results.nameMatches.isEmpty, "\(query)")
            #expect(results.contentMatches.map(\.item.path) == ["a.md"], "\(query)")
        }
        let pictures = try search("file:.png -tag:x", ["a.md": "a.png"], attachments: attachments)
        #expect(pictures.nameMatches.map(\.item.path) == ["Anexos/foto.png"])
        #expect(pictures.contentMatches.isEmpty)
    }

    @Test func namesIgnoreAccentsButTextDoesNot() throws {
        let results = try search("diario", ["Diário.md": "", "Notas.md": "Escrevo no diário."])
        #expect(results.nameMatches.map(\.item.path) == ["Diário.md"])
        // As in Obsidian, the text has to hold the accents typed.
        #expect(results.contentMatches.isEmpty)
    }

    @Test func matchCase() throws {
        let notes = ["a.md": "HappyCat", "b.md": "happycat"]
        #expect(try paths("match-case:HappyCat", notes) == ["a.md"])
        #expect(try paths("HappyCat", notes) == ["a.md", "b.md"])
        #expect(try paths("match-case:(happycat OR Nothing)", notes) == ["b.md"])
    }

    @Test func tagsMatchTheirNestedTags() throws {
        let notes = [
            "a.md": "Some #idea/visual text",
            "b.md": "#visual",
            "c.md": "---\ntags: [idea]\n---\nbody",
            "d.md": "```\n#idea\n```",
            "e.md": "#ideas",
        ]
        #expect(try paths("tag:#idea", notes) == ["a.md", "c.md"])
        #expect(try paths("tag:IDEA/visual", notes) == ["a.md"])
        #expect(try paths("tag:visual", notes) == ["b.md"])
        #expect(try paths("idea -tag:idea", notes) == ["d.md", "e.md"])

        let results = try search("tag:idea", notes)
        let inline = try #require(results.contentMatches.first { $0.item.path == "a.md" })
        #expect(inline.lines.map(highlighted) == [["#idea/visual"]])
        // A tag from the frontmatter shows its property's line.
        let frontmatter = try #require(results.contentMatches.first { $0.item.path == "c.md" })
        #expect(frontmatter.lines.map(\.line) == [1])
    }

    @Test func lineNeedsEveryWordOnOneLine() throws {
        let notes = ["a.md": "mix flour\nsugar", "b.md": "mix\nflour"]
        #expect(try paths("line:(mix flour)", notes) == ["a.md"])
        #expect(try paths("mix -line:(mix flour)", notes) == ["b.md"])
        #expect(try lines("line:(sugar OR flour)", "mix flour\nsugar\nflour") == [0, 1, 2])
        // A line that matches only by what it lacks still shows.
        #expect(try lines("line:(-mix)", "mix\nflour") == [1])
    }

    @Test func blockNeedsEveryWordInOneBlock() throws {
        let notes = [
            "paragraph.md": "dog and\ncat\n\nother",
            "split.md": "dog\n\ncat",
            "items.md": "- dog\n- cat",
            "fence.md": "```\ndog\n\ncat\n```",
            "item with more lines.md": "- dog\n  and a cat",
        ]
        #expect(try paths("block:(dog cat)", notes) == ["fence.md", "item with more lines.md", "paragraph.md"])
    }

    @Test func sectionRunsFromOneHeadingToTheNext() throws {
        let notes = [
            "a.md": "# One\ndog\n\ncat\n# Two\nbird",
            "b.md": "# One\ndog\n## Two\ncat",
            "c.md": "dog\n```\n# a comment, not a heading\n```\ncat",
            "d.md": "---\ntitle: dog\n---\ncat\n# One",
        ]
        #expect(try paths("section:(dog cat)", notes) == ["a.md", "c.md", "d.md"])
    }

    @Test func tasks() throws {
        let text = "- [ ] call mom\n- [x] email boss\n* [-] call off\n\nplain call\n> - [ ] call from a callout\n1. [ ] call back"
        #expect(try lines("task:call", text) == [0, 2, 5, 6])
        #expect(try lines("task-todo:call", text) == [0, 5, 6])
        #expect(try lines("task-done:email", text) == [1])
        #expect(try lines("task-done:call", text) == [2])
        #expect(try lines("task-todo:", text) == [0, 5, 6])
        // The box isn't part of the task's text.
        #expect(try lines("task:x", "- [x] done") == [])
        // A task runs over the lines of its list item, as a block does.
        #expect(try lines("task:(call mom)", "- [ ] call\n  mom tomorrow\n- [ ] mom") == [0, 1])
    }

    @Test func properties() throws {
        let notes = [
            "a.md": "---\nstatus: Draft\nduration: 3\naliases:\ntags: [a, b]\ndate: 2026-11-29\n---\n",
            "b.md": "---\nstatus: Published\nduration: 10\n---\n",
            "c.md": "no properties, but a status: Draft",
        ]
        #expect(try paths("[status]", notes) == ["a.md", "b.md"])
        #expect(try paths("[Status:draft]", notes) == ["a.md"])
        #expect(try paths("[status:Draft OR Published]", notes) == ["a.md", "b.md"])
        #expect(try paths("[status:-draft]", notes) == ["b.md"])
        #expect(try paths("[duration:<5]", notes) == ["a.md"])
        #expect(try paths("[duration:>5]", notes) == ["b.md"])
        #expect(try paths("[aliases:null]", notes) == ["a.md"])
        #expect(try paths("[status:null]", notes).isEmpty)
        #expect(try paths("[tags:b]", notes) == ["a.md"])
        #expect(try paths("[date:>2026-11-01]", notes) == ["a.md"])

        let found = try #require(try search("[status]", notes).contentMatches.first)
        #expect(found.lines.map(\.line) == [1])
        #expect(found.lines.map(highlighted) == [["status"]])
    }

    @Test func aLinkPropertyMatchesAsWritten() throws {
        let notes = [
            "a.md": "---\nlink: \"[[Some Note|Alias]]\"\nprojetos: [\"[[bulk]]\", \"[[other]]\"]\n---\n",
            "b.md": "---\nprojetos: [\"[[bulky]]\"]\n---\n",
        ]
        #expect(try paths("[link:Some]", notes) == ["a.md"])
        #expect(try paths("[link:Alias]", notes) == ["a.md"])
        #expect(try paths("[link:\"[[Some Note|Alias]]\"]", notes) == ["a.md"])
        #expect(try paths("[projetos:\"[[bulk]]\"]", notes) == ["a.md"])
        #expect(try paths("[projetos:[[bulk]]]", notes) == ["a.md"])
        #expect(try paths("[projetos:bulk]", notes) == ["a.md", "b.md"])
        #expect(try paths("[projetos:-\"[[bulk]]\"]", notes) == ["b.md"])
    }

    @Test func regularExpressions() throws {
        let notes = ["a.md": "on 2022-01-01 we met", "b.md": "on 2022-1-1"]
        #expect(try paths(#"/\d{4}-\d{2}-\d{2}/"#, notes) == ["a.md"])
        #expect(try search(#"/\d{4}-\d{2}-\d{2}/"#, notes).contentMatches.first?.lines.map(highlighted) == [["2022-01-01"]])
        #expect(try paths("/MET/", notes) == ["a.md"])
        #expect(try paths("match-case:/MET/", notes).isEmpty)
        #expect(try paths("/(/", notes).isEmpty)
        #expect(try paths("path:/^a\\./", notes) == ["a.md"])
        #expect(try lines(#"/^- \[ \]/"#, "text\n- [ ] open\n- [x] done") == [1])
    }

    @Test func aRegularExpressionHasToMatchSomeText() throws {
        let result = try #require(try search("/a*/", ["Note.md": "abc\ndef\nxxxxxxxxxx"]).contentMatches.first)
        #expect(result.matchCount == 1)
        #expect(result.lines.map(\.line) == [0])
        #expect(try search("/^/", ["Note.md": "text"], attachments: ["foto.png"]).isEmpty)
        #expect(try paths("[status:/x*/]", ["a.md": "---\nstatus: done\n---\n"]).isEmpty)
    }

    // MARK: Results

    @Test func linesShowTheirMatches() throws {
        let text = "# Title\n\n  Some text with Work and work.\nwork again"
        let result = try #require(try search("work", ["Note.md": text]).contentMatches.first)
        #expect(result.lines.map(\.line) == [2, 3])
        #expect(result.lines[0].text == "Some text with Work and work.")
        #expect(highlighted(result.lines[0]) == ["Work", "work"])
        #expect((text as NSString).substring(with: result.lines[0].range) == "Work")
        #expect(result.matchCount == 3)
        #expect(result.lineCount == 2)
    }

    @Test func overlappingMatchesHighlightOnce() throws {
        let result = try #require(try search("work worker", ["Note.md": "a worker"]).contentMatches.first)
        #expect(result.lines.map(highlighted) == [["worker"]])
        #expect(result.matchCount == 1)
    }

    @Test func aLongLineIsCutAroundItsFirstMatch() throws {
        let line = String(repeating: "lorem ipsum ", count: 20) + "needle" + String(repeating: " dolor sit", count: 20)
        let result = try #require(try search("needle", ["Note.md": "Intro\n" + line]).contentMatches.first)
        let shown = try #require(result.lines.first)
        #expect(shown.text.hasPrefix("…"))
        #expect(shown.text.hasSuffix("…"))
        #expect(shown.text.count <= SearchLine.maxLength + 2)
        #expect(highlighted(shown) == ["needle"])
        #expect(shown.line == 1)
    }

    @Test func manyLinesAreCappedButCounted() throws {
        let text = Array(repeating: "match", count: 50).joined(separator: "\n")
        let result = try #require(try search("match", ["Note.md": text]).contentMatches.first)
        #expect(result.lines.count == VaultSearch.maxLinesPerFile)
        #expect(result.lineCount == 50)
        #expect(result.matchCount == 50)
    }

    @Test func resultsAreSortedByName() throws {
        let notes = ["b/Zeta.md": "x", "a/beta.md": "x", "Alpha.md": "x", "Note 10.md": "x", "Note 9.md": "x"]
        #expect(try search("x", notes).contentMatches.map(\.item.name) == ["Alpha", "beta", "Note 9", "Note 10", "Zeta"])
    }

    @Test func stopsWhenTheTaskIsCancelled() async throws {
        let documents = (0..<100).map { SearchDocument(item: item("Note \($0).md"), text: "text") }
        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try VaultSearch.run(SearchQuery(parsing: "text"), in: documents)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aSlowRegularExpressionStopsWhenTheTaskIsCancelled() async throws {
        // `(a+)+$` tries every way to split the a's before it gives up at the `!`. With 40 a's that would outlast any
        // test run, so the search only ends if the cancel stops it, however late a busy machine delivers the cancel.
        let documents = [SearchDocument(item: item("Note.md"), text: String(repeating: "a", count: 40) + "!")]
        let task = Task.detached {
            try VaultSearch.run(SearchQuery(parsing: "/(a+)+$/"), in: documents)
        }
        try await Task.sleep(for: .milliseconds(50))
        // Timed from the cancel: with the whole suite running, the 50 ms sleep can wake seconds late.
        let clock = ContinuousClock()
        let start = clock.now
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(clock.now - start < .seconds(3))
    }

    // MARK: Through the index

    @Test func searchesTheSampleVaultThroughTheIndex() async throws {
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(sampleVault).allFiles)

        let ideas = try await index.search(SearchQuery(parsing: "tag:#ideia"))
        #expect(ideas.contentMatches.map(\.item.path) == ["Ideias soltas.md"])
        #expect(ideas.contentMatches.first?.lines.map(\.line) == [2, 3])

        let search = try await index.search(SearchQuery(parsing: "task-todo:busca"))
        let roadmap = try #require(search.contentMatches.first)
        #expect(roadmap.item.path == "Projetos/Roteiro do app.md")
        #expect(roadmap.lines.map(\.text) == ["- [ ] Busca full-text"])

        let named = try await index.search(SearchQuery(parsing: "roteiro"))
        #expect(named.nameMatches.map(\.item.path) == ["Projetos/Roteiro do app.md"])
        #expect(named.contentMatches.map(\.item.path).contains("Bem-vindo.md"))
    }
}
