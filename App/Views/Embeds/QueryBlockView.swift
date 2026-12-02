import SwiftUI
import VaultKit

/// A ```query block: the vault searched for the block's text, in Obsidian's search syntax, with the files it finds
/// in the order the sidebar's search lists them, each with its matching lines and how many matches it has. A click
/// opens a file, or its note at the line. The results follow the vault as notes change.
struct QueryBlockView: View {
    let query: String
    let context: BlockContext
    @State private var model = QueryBlockModel()
    @Environment(\.typography) private var typography

    /// The rows sit in the note's stack, which lays out all of them, so a query that matches much of the vault stops
    /// here and leaves the rest to the sidebar's search.
    static let maxFiles = 50
    static let maxLines = 5

    private struct Refresh: Hashable {
        let query: String
        let generation: Int
    }

    var body: some View {
        if let vault = context.vault {
            results(in: vault)
        } else {
            // Nothing to search without a vault, so the block shows its text.
            Text(query)
                .font(.system(size: typography.codeSize, design: .monospaced))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        }
    }

    private var oneLineQuery: String {
        Self.searchText(for: query)
    }

    /// The block's text on one line, as the sidebar's search field takes it.
    static func searchText(for query: String) -> String {
        query.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }

    private func results(in vault: VaultModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(vault)
            Divider()
            content(vault)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        // A quote or a done task around the block would grey out or strike through the results. With a style set
        // here, the buttons need their own colors.
        .foregroundStyle(Color.primary)
        .strikethrough(false)
        // Reading view makes its text selectable, which would take the clicks on the rows.
        .textSelection(.disabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search results for \(oneLineQuery)")
        .task(id: Refresh(query: query, generation: vault.indexGeneration)) {
            #if DEBUG
            EditorDriver.track(model)
            #endif
            await model.search(query, in: vault)
        }
    }

    private func header(_ vault: VaultModel) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(oneLineQuery)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(oneLineQuery)
            Spacer(minLength: 8)
            if let results = model.results, !model.isEmptyQuery {
                Text(results.count == 1 ? "1 result" : "\(results.count) results")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button {
                vault.searchRequest = oneLineQuery
            } label: {
                // Like an embed's Open button. The sidebar glyph is the one that shows and hides the sidebar.
                Image(systemName: "arrow.up.forward.square")
                    .foregroundStyle(model.isEmptyQuery ? .tertiary : .secondary)
            }
            .buttonStyle(.borderless)
            .help("Show in Search")
            .accessibilityLabel("Show in Search")
            .disabled(model.isEmptyQuery)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func content(_ vault: VaultModel) -> some View {
        if model.isEmptyQuery {
            // As after a lone quote or `tag:`, which the search reads as nothing to look for.
            message("The search starts once there's something to look for.")
        } else if let results = model.results {
            if results.isEmpty {
                message("No results")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(results.prefix(Self.maxFiles)) { result in
                        QueryResultRow(result: result, vault: vault) { vault.searchRequest = oneLineQuery }
                    }
                    if results.count > Self.maxFiles {
                        let more = results.count - Self.maxFiles
                        Button {
                            vault.searchRequest = oneLineQuery
                        } label: {
                            Text(more == 1 ? "1 more file…" : "\(more) more files…")
                                .foregroundStyle(Color(nsColor: .linkColor))
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                        .help("Show every result in Search")
                    }
                }
                .padding(12)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .padding(12)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Searching")
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file the query found, with the lines where it matched, the matches in bold.
private struct QueryResultRow: View {
    let result: SearchResult
    let vault: VaultModel
    let showInSearch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                vault.reveal(result.item)
            } label: {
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
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Open “\(result.item.name)”")
            .contextMenu { menu() }
            .accessibilityValue(result.matchCount == 1 ? "1 match" : result.matchCount > 1 ? "\(result.matchCount) matches" : "")

            ForEach(result.lines.prefix(QueryBlockView.maxLines)) { line in
                Button {
                    vault.reveal(result.item, selecting: line.range, line: line.line)
                } label: {
                    Text(Self.snippet(line))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .padding(.leading, 26)
                .help("Show line \(line.line + 1) of “\(result.item.name)”")
                .accessibilityValue("Line \(line.line + 1)")
                .contextMenu {
                    Button("Show Line \(line.line + 1)") {
                        vault.reveal(result.item, selecting: line.range, line: line.line)
                    }
                    menu()
                }
            }
            let more = result.lineCount - min(result.lines.count, QueryBlockView.maxLines)
            if more > 0 {
                Text(more == 1 ? "1 more line" : "\(more) more lines")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 26)
            }
        }
    }

    @ViewBuilder
    private func menu() -> some View {
        Button("Open") { vault.reveal(result.item) }
        Divider()
        Button("Show in Search", action: showInSearch)
    }

    private static func snippet(_ line: SearchLine) -> AttributedString {
        var snippet = AttributedString(line.text)
        for highlight in line.highlights {
            guard let range = Range(highlight, in: snippet) else { continue }
            snippet[range].inlinePresentationIntent = .stronglyEmphasized
            snippet[range].foregroundColor = .primary
        }
        return snippet
    }
}

/// What a query block found, searched on the index's actor. It's an object so the debug driver can list the blocks
/// on screen.
@Observable
final class QueryBlockModel {
    private(set) var query = ""
    /// Files whose name matches, then notes whose text does. Nil until the first search ends.
    private(set) var results: [SearchResult]?
    /// A block with nothing to search for would match every file, so it doesn't search.
    private(set) var isEmptyQuery = false

    func search(_ text: String, in vault: VaultModel) async {
        let parsed = SearchQuery(parsing: text)
        query = text
        guard !parsed.isEmpty else {
            isEmptyQuery = true
            results = []
            return
        }
        isEmptyQuery = false
        guard let found = try? await vault.index.search(parsed), !Task.isCancelled else { return }
        let ranked = found.rankingLast(vault.config.excludedFiles)
        results = ranked.nameMatches + ranked.contentMatches
    }
}
