import Foundation
import Testing
@testable import VaultKit

/// Custom summaries and the list functions they use.
@Suite struct BaseSummaryTests {
    let vault = SyntheticVault([
        "Lancamentos/Mercado.md": "---\ndata: 2026-11-10\nvalor: 300\n---\n",
        "Lancamentos/Luz.md": "---\ndata: 2026-10-05\nvalor: 120\n---\n",
        "Lancamentos/Agua.md": "---\nvalor: 80\n---\n",
    ])

    /// A base that defines `Earliest` itself, as a real one does, and a `Sum` that formats the total.
    static let base = """
        summaries:
          Earliest: values.earliest()
          Sum: "'R$ ' + values.sum()"
        views:
          - type: table
            name: Todos
            order: [file.name, data, valor]
            summaries:
              data: Earliest
              valor: Sum
        """

    @Test func preferTheBasesOwnSummaryToABuiltInOne() throws {
        let query = vault.query(Self.base)
        let table = query.table(for: try BaseFile.parse(Self.base).views[0])
        #expect(table.summaries[1]?.value.text == "2026-10-05")
        #expect(table.summaries[2]?.value == .string("R$ 500"))
    }

    @Test(arguments: testZones) func findsTheEarliestAndLatestDates(zone: String) {
        inZone(zone) {
            #expect(evaluate("[date('2026-11-01'), date('2026-10-01'), 3, 'x'].earliest().format('YYYY-MM-DD')") == .string("2026-10-01"))
            #expect(evaluate("[date('2026-11-01'), date('2026-10-01')].latest().format('YYYY-MM-DD')") == .string("2026-11-01"))
            #expect(evaluate("[1, 2].earliest()") == .null)
            #expect(evaluate("[].latest()") == .null)
        }
    }
}
