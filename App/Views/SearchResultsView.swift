import SwiftUI
import VaultKit

/// The sidebar while its search field holds text, like Obsidian's search pane: the files whose name
/// matches, then the notes whose text matches, each with the lines it matched on. The search field reads
/// Obsidian's search syntax.
struct SearchResultsView: View {
    let vault: VaultModel
    let text: String
    @State private var found: Found?
    /// The line row selected with the arrow keys. A file row's selection is the vault's.
    @State private var selectedLine: LineID?
    /// Files whose lines show or hide unlike the rest of their section.
    @State private var toggledFiles: Set<String> = []

    /// Results and the text they were found for, so an empty result for older text doesn't show.
    private struct Found {
        let text: String
        let results: SearchResults
        /// Whether the notes found by their text show their lines until folded by hand.
        let showsContentLines: Bool

        init(text: String, results: SearchResults) {
            self.text = text
            self.results = results
            // Thousands of line rows would slow the sidebar down, as for the first letter of a search.
            showsContentLines = results.contentMatches.reduce(0) { $0 + $1.lines.count } <= SearchResultsView.maxShownLines
        }
    }

    private struct Refresh: Hashable {
        let text: String
        let generation: Int
    }

    /// Past this many lines, the notes found by their text start folded.
    private static let maxShownLines = 200

    var body: some View {
        let hasQuery = !SearchQuery(parsing: text).isEmpty
        List(selection: selection) {
            if let found {
                // A note whose name matches is usually the one wanted, so its lines start folded.
                section("File Names", found.results.nameMatches, linesShown: false)
                section("Note Contents", found.results.contentMatches, linesShown: found.showsContentLines)
            } else if hasQuery {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Searching")
            }
        }
        .overlay {
            if let found, found.text == text, found.results.isEmpty {
                ContentUnavailableView.search(text: text)
            } else if found == nil, !hasQuery {
                // As after a lone quote or `tag:`, before any results to keep showing.
                ContentUnavailableView(
                    "Keep Typing", systemImage: "magnifyingglass",
                    description: Text("The search starts once there's something to look for.")
                )
            }
        }
        .contextMenu(forSelectionType: SearchRow.self) { rows in
            if let action = rows.first.flatMap(action(for:)) {
                Button(action.title) { action() }
            }
        } primaryAction: { rows in
            rows.first.flatMap(action(for:))?()
        }
        .focusedValue(\.openSelectedRow, selection.wrappedValue.flatMap(action(for:)))
        // Runs again, cancelling the search before it, when the text changes and when a note changes.
        .task(id: Refresh(text: text, generation: vault.indexGeneration)) {
            await search()
        }
        .onChange(of: vault.selection) {
            if selectedLine?.path != vault.selection {
                selectedLine = nil
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ results: [SearchResult], linesShown: Bool) -> some View {
        if !results.isEmpty {
            Section {
                ForEach(results) { result in
                    if result.lines.isEmpty {
                        ResultRow(result: result)
                            .tag(SearchRow.file(result.item.path))
                    } else {
                        DisclosureGroup(isExpanded: expansion(of: result, shownByDefault: linesShown)) {
                            ForEach(result.lines) { line in
                                LineRow(line: line, file: result.item) {
                                    reveal(line, in: result.item)
                                }
                                .tag(SearchRow.line(LineID(path: result.item.path, line: line.id)))
                            }
                            if result.lineCount > result.lines.count {
                                let more = result.lineCount - result.lines.count
                                Text(more == 1 ? "1 more line" : "\(more) more lines")
                                    .font(.callout)
                                    .foregroundStyle(.tertiary)
                            }
                        } label: {
                            ResultRow(result: result)
                        }
                        .tag(SearchRow.file(result.item.path))
                    }
                }
            } header: {
                SearchSectionHeader(title: title, count: results.count)
            }
        }
    }

    /// File rows open their file when selected, as in the file tree. A line row opens its note at the line
    /// only when clicked or on Return, so the arrow keys can move through the lines.
    private var selection: Binding<SearchRow?> {
        Binding {
            selectedLine.map(SearchRow.line) ?? vault.selection.map(SearchRow.file)
        } set: { row in
            switch row {
            case .file(let path):
                selectedLine = nil
                vault.selection = path
            case .line(let line):
                selectedLine = line
            case nil:
                selectedLine = nil
            }
        }
    }

    private func expansion(of result: SearchResult, shownByDefault: Bool) -> Binding<Bool> {
        Binding {
            toggledFiles.contains(result.id) != shownByDefault
        } set: { isExpanded in
            if isExpanded == shownByDefault {
                toggledFiles.remove(result.id)
            } else {
                toggledFiles.insert(result.id)
            }
        }
    }

    private func action(for row: SearchRow) -> SelectedRowAction? {
        let results = (found?.results.nameMatches ?? []) + (found?.results.contentMatches ?? [])
        switch row {
        case .file(let path):
            guard let item = results.first(where: { $0.item.path == path })?.item else { return nil }
            return SelectedRowAction(row: row, title: "Open “\(item.name)”") { vault.reveal(item) }
        case .line(let id):
            guard let result = results.first(where: { $0.item.path == id.path }),
                  let line = result.lines.first(where: { $0.id == id.line }) else { return nil }
            return SelectedRowAction(row: row, title: "Show in “\(result.item.name)”") { reveal(line, in: result.item) }
        }
    }

    private func reveal(_ line: SearchLine, in item: VaultItem) {
        selectedLine = LineID(path: item.path, line: line.id)
        vault.reveal(item, at: line)
    }

    private func search() async {
        // Waits for a pause in typing.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let query = SearchQuery(parsing: text)
        // An empty query would match every file. The previous results stay until there's something to search for.
        guard !query.isEmpty else { return }
        // The index searches on its own actor, off the main thread, and stops early when this task is cancelled.
        guard let results = try? await vault.index.search(query), !Task.isCancelled else { return }
        let newFound = Found(text: text, results: results.rankingLast(vault.config.excludedFiles))
        // Folds changed by hand belong to other results, and would flip if Note Contents changed its default.
        if found?.text != text || found?.showsContentLines != newFound.showsContentLines {
            toggledFiles = []
        }
        found = newFound
    }
}

private struct LineID: Hashable {
    let path: String
    let line: SearchLine.ID
}

/// A row the list can select, so the arrow keys move through the results.
private enum SearchRow: Hashable {
    case file(String)
    case line(LineID)
}

private struct ResultRow: View {
    let result: SearchResult

    var body: some View {
        HStack {
            ItemRow(item: result.item, showsFolder: true)
            Spacer()
            if result.matchCount > 0 {
                Text(result.matchCount, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    // The row's value reads the count with its unit.
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(result.matchCount == 1 ? "1 match" : result.matchCount > 1 ? "\(result.matchCount) matches" : "")
    }
}

/// A line where the query matched, with the matches in bold.
private struct LineRow: View {
    let line: SearchLine
    let file: VaultItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(snippet)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(line.help(in: file))
        .accessibilityValue(line.place)
    }

    private var snippet: AttributedString {
        var snippet = AttributedString(line.text)
        for highlight in line.highlights {
            guard let range = Range(highlight, in: snippet) else { continue }
            snippet[range].inlinePresentationIntent = .stronglyEmphasized
            snippet[range].foregroundColor = .primary
        }
        return snippet
    }
}

extension SearchLine {
    /// What a click on the line does.
    func help(in file: VaultItem) -> String {
        card == nil ? "Show line \(line + 1) of “\(file.name)”" : "Show the card in “\(file.name)”"
    }

    /// Where the line is, for VoiceOver.
    var place: String {
        card == nil ? "Line \(line + 1)" : "Line \(line + 1) of a card"
    }
}

private struct SearchSectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(count == 1 ? "1 file" : "\(count) files")
    }
}
