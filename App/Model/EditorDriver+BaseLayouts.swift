#if DEBUG
import AppKit
import VaultKit

/// Steps for the cards, list and kanban layouts, on the open base or the embed `bembed=` points at.
///
/// - `blayout` prints the view on screen as its layout draws it: each group, then each card with its title, the
///   other values it shows and its cover (`file:PATH`, `web:URL`, `color:#HEX` or `none`), or each list line with its
///   marker and values.
/// - `bopen=PATH` opens a card's note, as a click on the card does, and prints the note that opened.
extension EditorDriver {
    static let baseLayoutSteps: Set = ["blayout", "bopen"]

    static func driveBaseLayouts(_ command: String, _ argument: String) async -> Bool {
        guard let document = baseTarget ?? vault?.openBase else {
            print("drive=error no base")
            return false
        }
        for _ in 0..<50 where document.table == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let table = document.table else {
            print("drive=error no table")
            return false
        }
        switch command {
        case "blayout":
            printLayout(of: document, table: table)
        case "bopen":
            guard let row = table.rows.first(where: { $0.item.path == argument }) else {
                print("drive=error no card: \(argument)")
                return false
            }
            vault?.reveal(row.item)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=bopen \(vault?.openNote?.item.path ?? "none")")
        default:
            return false
        }
        return true
    }

    private static func printLayout(of document: BaseDocument, table: BaseTable) {
        let layout = document.currentView?.layout ?? .init()
        print("drive=blayout type=\(document.layoutKind.rawValue) note=\(document.viewTypeNote ?? "none")")
        let groups = table.filledGroups.map { $0.map { ($0.value.isEmpty ? "None" : $0.value.text, $0.rows) } } ?? [(nil, table.rows)]
        for (name, rows) in groups {
            if let name { print("drive=bgroup \(name) \(rows.count)") }
            switch document.layoutKind {
            case .cards:
                for row in rows {
                    print("drive=bcard \(cardText(row, table: table, document: document))")
                }
            case .list:
                for item in layout.listItems(rows) {
                    let marker = switch layout.markers {
                    case .bullet: "•"
                    case .number: "\(item.number)."
                    case .none: ""
                    }
                    let values = item.cells.map { shownText(item.row, $0, table: table) }
                    let line = layout.indentsProperties ? values.joined(separator: " / ") : values.joined(separator: layout.listSeparator)
                    print("drive=blist \(marker) \(line)")
                }
            case .table, .kanban:
                print("drive=btable rows=\(rows.count)")
            }
        }
    }

    /// A card as it shows: its title, its other values that aren't empty, and its cover.
    static func cardText(_ row: BaseTable.Row, table: BaseTable, document: BaseDocument) -> String {
        let properties = row.cells.indices.dropFirst().filter { !row.cells[$0].isEmpty }.map { "\(table.columns[$0].title): \(shownText(row, $0, table: table))" }
        let cover: String = switch row.image.flatMap({ BaseCover.cover(for: $0, from: row.item.path, resolver: document.vault.resolver) }) {
        case .file(let item): "file:\(item.path)"
        case .web(let url): "web:\(url.absoluteString)"
        case .color(let hex): "color:\(hex)"
        case nil: "none"
        }
        return "\(shownText(row, 0, table: table)) \(properties) cover=\(document.currentView?.layout.image == nil ? "-" : cover)"
    }

    private static func shownText(_ row: BaseTable.Row, _ index: Int, table: BaseTable) -> String {
        guard table.columns.indices.contains(index), table.columns[index].key != "file.name" else { return row.item.name }
        return row.cells[index].shownText()
    }
}
#endif
