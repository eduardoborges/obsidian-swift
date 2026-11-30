import Foundation
import Testing
@testable import VaultKit

/// Prints how long the per-keystroke analysis takes on a long note. Run in release for real numbers:
/// `swift test -c release --filter PerformanceTests`.
@Suite struct PerformanceTests {
    @Test func analyzeLongNote() {
        let block = "## Section\nSome **bold** text with a [[Link]] and #tag.\n- [ ] a task\n- item with `code`\n\n"
        let note = String(repeating: block, count: 1000)
        let clock = ContinuousClock()
        let highlight = clock.measure { _ = SyntaxHighlighter.spans(in: note) }
        let analyze = clock.measure { _ = LivePreview.analyze(note) }
        print("perf: 5000 lines, highlighter \(highlight), full analysis \(analyze)")
    }
}
