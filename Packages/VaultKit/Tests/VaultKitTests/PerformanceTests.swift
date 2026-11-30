import Foundation
import Testing
@testable import VaultKit

/// Prints timings for work that runs on every keystroke or every time a base refreshes. Run in release
/// for real numbers: `swift test -c release --filter PerformanceTests`.
@Suite struct PerformanceTests {
    @Test func analyzeLongNote() {
        let block = "## Section\nSome **bold** text with a [[Link]] and #tag.\n- [ ] a task\n- item with `code`\n\n"
        let note = String(repeating: block, count: 1000)
        let clock = ContinuousClock()
        let highlight = clock.measure { _ = SyntaxHighlighter.spans(in: note) }
        let analyze = clock.measure { _ = LivePreview.analyze(note) }
        print("perf: 5000 lines, highlighter \(highlight), full analysis \(analyze)")
    }

    @Test func runBaseOverManyNotes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "base-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for index in 0..<2000 {
            let note = "---\ntipo: livro\npaginas: \(index)\nlido: \(index.isMultiple(of: 2))\n---\n# Nota \(index)\nTexto com [[Outra]] e #tag.\n"
            try Data(note.utf8).write(to: folder.appending(path: "Nota \(index).md"))
        }
        let base = try BaseFile.parse("""
        filters: 'tipo == "livro"'
        formulas:
          dobro: 'paginas * 2'
        views:
          - type: table
            name: T
            order: [file.name, paginas, formula.dobro, lido]
            summaries: {paginas: Sum, lido: Checked}
        """)

        let clock = ContinuousClock()
        let tree = try VaultScanner.scan(folder)
        var records: [BaseRecord] = []
        let load = clock.measure { records = tree.allFiles.map(BaseRecord.load) }
        let query = BaseQuery(base: base, basePath: "", records: records, resolver: LinkResolver(tree: tree))
        var table: BaseTable?
        let run = clock.measure { table = query.table(for: base.views[0]) }
        #expect(table?.rows.count == 2000)
        print("perf: 2000 notes, reading files \(load), filters, formulas and summaries \(run)")
    }

    /// Opens every base in a copy of a real vault twice: reading every file, as bases did before the index,
    /// and through an index that is already built. Only reads the vault.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: realVault.path(percentEncoded: false))))
    func openRealBasesThroughTheIndex() async throws {
        let clock = ContinuousClock()
        var tree: [VaultItem] = []
        let scan = try clock.measure { tree = try VaultScanner.scan(realVault) }
        let files = tree.allFiles
        let resolver = LinkResolver(tree: tree)

        let index = VaultIndex()
        let build = await clock.measure { await index.update(files: files) }
        let reads = await index.readCount
        let statPass = await clock.measure { await index.update(files: files) }

        var fullRead = Duration.zero
        var warm = Duration.zero
        let bases = files.filter { $0.kind == .base }
        for item in bases {
            let base = try BaseFile.parse(try NoteStore.load(item.url).text)
            var read: [BaseTable] = []
            var indexed: [BaseTable] = []
            fullRead += clock.measure {
                let query = BaseQuery(base: base, basePath: item.path, records: files.map(BaseRecord.load), resolver: resolver)
                read = base.views.map(query.table(for:))
            }
            warm += await clock.measure {
                let query = BaseQuery(base: base, basePath: item.path, records: await index.records(for: files), resolver: resolver)
                indexed = base.views.map(query.table(for:))
            }
            #expect(indexed.map { $0.rows.map(\.item.path) } == read.map { $0.rows.map(\.item.path) })
            #expect(indexed.map { $0.rows.map(\.cells) } == read.map { $0.rows.map(\.cells) })
        }

        #expect(reads == files.filter { $0.kind == .note }.count)
        #expect(await index.readCount == reads, "Opening a base through a warm index read a file")
        print("perf: \(files.count) files, \(reads) notes, \(bases.count) bases. Scan \(scan), index build \(build), stat pass \(statPass). Opening every base: reading every file \(fullRead), warm index \(warm)")
    }
}

/// A copy of a real vault, kept in the app's container. `OS_PERF_VAULT` points to another one.
let realVault = ProcessInfo.processInfo.environment["OS_PERF_VAULT"].map { URL(filePath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Containers/dev.obsidianswift.app/Data/Notas-copia")

extension PerformanceTests {
    /// Finds the backlinks of the notes in a copy of a real vault through a built index, the work the backlinks
    /// inspector does each time a note opens or the vault changes. Only reads the vault.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: realVault.path(percentEncoded: false))))
    func findRealBacklinks() async throws {
        let tree = try VaultScanner.scan(realVault)
        let files = tree.allFiles
        let resolver = LinkResolver(tree: tree)
        let index = VaultIndex()
        await index.update(files: files)
        let entries = await index.allEntries

        let clock = ContinuousClock()
        let notes = files.filter { $0.kind == .note }
        var slowest = (Duration.zero, "")
        var total = Duration.zero
        var linked = 0
        var unlinked = 0
        for note in notes.prefix(100) {
            var backlinks = Backlinks.none
            let time = clock.measure { backlinks = Backlinks(to: note, in: entries, resolver: resolver) }
            total += time
            linked += backlinks.linked.map(\.mentions.count).reduce(0, +)
            unlinked += backlinks.unlinked.map(\.mentions.count).reduce(0, +)
            if time > slowest.0 { slowest = (time, note.path) }
        }
        print("perf: backlinks of \(min(notes.count, 100)) notes in \(files.count) files, \(linked) linked and \(unlinked) unlinked mentions. Total \(total), slowest \(slowest.0) for \(slowest.1)")
    }
}

extension PerformanceTests {
    /// Runs searches over a copy of a real vault through a built index, the work the sidebar does after each
    /// pause in typing. Only reads the vault.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: realVault.path(percentEncoded: false))))
    func searchRealVault() async throws {
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(realVault).allFiles)

        let clock = ContinuousClock()
        let queries = [
            "a", "de", "reunião", "\"para o\"", "tag:#diario", "line:(hoje amanhã)", "block:(app swift)",
            "section:(obsidian -swift)", "task-todo:", #"/\d{4}-\d{2}-\d{2}/"#, "[status]", "file:2026 -tag:x",
        ]
        for text in queries {
            var results = SearchResults.none
            let time = try await clock.measure { results = try await index.search(SearchQuery(parsing: text)) }
            let lines = results.contentMatches.map(\.lineCount).reduce(0, +)
            print("perf: search \(text) found \(results.nameMatches.count) by name, \(results.contentMatches.count) by content with \(lines) lines in \(time)")
        }
    }
}

extension PerformanceTests {
    /// Builds the quick switcher's catalog for a copy of a real vault and ranks its files for a few queries,
    /// as each keystroke in the switcher does. Only reads the vault.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: realVault.path(percentEncoded: false))))
    func quickOpenRealVault() async throws {
        let files = try VaultScanner.scan(realVault).allFiles
        let index = VaultIndex()
        await index.update(files: files)
        let aliases = await index.aliases

        let clock = ContinuousClock()
        var catalog = QuickOpenCatalog(files: [])
        let build = clock.measure { catalog = QuickOpenCatalog(files: files, aliases: aliases) }
        for query in ["", "a", "di", "reun", "diario 2026", "projetos app swift", "zzzz"] {
            var rows: [QuickOpenRow] = []
            let time = clock.measure { rows = catalog.rows(for: query, recent: [], limit: 100) }
            let top = rows.prefix(3).map { row in
                if case .file(let file) = row { file.title } else { "create" }
            }
            print("perf: quick open \"\(query)\" ranked \(files.count) files in \(time), top \(top)")
        }
        print("perf: quick open catalog of \(files.count) files with \(aliases.count) aliased notes built in \(build)")
    }
}
