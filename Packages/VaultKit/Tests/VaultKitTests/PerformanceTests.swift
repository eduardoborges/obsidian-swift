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
}
