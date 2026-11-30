import Foundation

/// The table as text, for the Results menu's Copy and Export CSV, and the rows a search keeps.
extension BaseTable {
    /// The words of a search, each of which a row has to contain.
    static func searchTerms(in search: String) -> [String] {
        search.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Tab-separated values: the column titles, then one line per row, as spreadsheets paste them.
    public var tabSeparated: String {
        lines.map { $0.map { Self.oneLine($0).replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") }
            .joined(separator: "\n") + "\n"
    }

    /// A Markdown table, as a note would hold it.
    public var markdownTable: String {
        let lines = lines.map { cells in
            "| " + cells.map { Self.oneLine($0).replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        let rule = "| " + columns.map { _ in "---" }.joined(separator: " | ") + " |"
        return ([lines[0], rule] + lines.dropFirst()).joined(separator: "\n") + "\n"
    }

    /// Comma-separated values as RFC 4180 writes them: a field with a comma, a quote or a line break goes in
    /// double quotes, with its quotes doubled.
    public var csv: String {
        lines.map { cells in
            cells.map { cell in
                guard cell.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return cell }
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    /// The header, then each row's cells as text. The name column holds the note's name, as the table shows
    /// it, without `.md`.
    private var lines: [[String]] {
        [columns.map(\.title)] + rows.map { row in
            zip(columns, row.cells).map { column, value in column.key == "file.name" ? row.item.name : value.exportText }
        }
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

extension BaseTable.Row {
    /// Whether some shown value contains each term, ignoring case and accents.
    func matches(_ terms: [String]) -> Bool {
        let texts = cells.map(\.exportText)
        return terms.allSatisfy { term in
            texts.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

extension BaseValue {
    /// The text a copied or exported cell holds: a link's label rather than its target, and nothing for an
    /// error, whose message isn't the note's data.
    var exportText: String {
        switch self {
        case .link(let link): link.label
        case .list(let items): items.map(\.exportText).joined(separator: ", ")
        case .error: ""
        default: text
        }
    }
}
