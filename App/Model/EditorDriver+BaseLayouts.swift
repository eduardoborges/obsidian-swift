#if DEBUG
import AppKit
import VaultKit

/// Steps for the cards, list and kanban layouts, on the open base or the embed `bembed=` points at.
///
/// - `blayout` prints the view on screen as its layout draws it: each group, then each card with its title, the
///   other values it shows and its cover (`file:PATH`, `web:URL`, `color:#HEX` or `none`), or each list line with its
///   marker and values.
/// - `bopen=PATH` opens a card's note, as a click on the card does, and prints the note that opened.
/// - `bcard=PATH>ID` drops the card of the file at `PATH` on the kanban column whose id is `ID` (its value's text, or
///   nothing for None), as a drag does, then prints the board once the change has loaded.
/// - `bfocus=PATH` gives that card the keyboard and prints the columns Base › Move Card to Column offers for it.
/// - `bcolumn=move:FROM>TO`, `hide:INDEX` and `new:INDEX` run a column's menu items, and `drop:ID>TARGET` drops the
///   header of column `ID` on the left half of column `TARGET` (`>>` for the right half), as a drag does.
/// - `bsetting=KEY:VALUE` changes a setting of the view on screen, as its control in the Views popover does, then
///   prints the layout. KEY is the key Obsidian writes: `cardSize`, `columnWidth` and `imageAspectRatio` take a
///   number, `image` a column key (nothing for no cover), `imageFit` `cover` or `contain`, `markers` `bullet`,
///   `number` or `none`, `indentProperties` `true` or `false`, and `separator` any text without `|`.
extension EditorDriver {
    static let baseLayoutSteps: Set = ["blayout", "bopen", "bcard", "bfocus", "bcolumn", "bsetting"]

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
        case "bsetting":
            guard let setting = layoutSetting(argument) else { return unknownLayoutStep(command, argument) }
            document.setLayout(setting)
            print("drive=bsetting error=\(document.editError ?? "none")")
            if let table = document.table { printLayout(of: document, table: table) }
        case "bopen":
            guard let row = table.rows.first(where: { $0.item.path == argument }) else {
                print("drive=error no card: \(argument)")
                return false
            }
            vault?.reveal(row.item)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=bopen \(vault?.openNote?.item.path ?? "none")")
        case "bcard":
            let parts = argument.split(separator: ">", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return unknownLayoutStep(command, argument) }
            let moved = document.moveCard(parts[0], toColumn: parts[1])
            print("drive=bcard moved=\(moved) error=\(document.editError ?? "none")")
            // A folder move and the reload after a write both finish in the background.
            try? await Task.sleep(for: .milliseconds(800))
            await document.load()
            if let table = document.table { printLayout(of: document, table: table) }
        case "bfocus":
            document.focusedCard = argument
            print("drive=bfocus \(document.destinations(forCard: argument).map(BaseDocument.columnName))")
        case "bcolumn":
            let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let rest = parts.count > 1 ? parts[1] : ""
            switch parts[0] {
            case "move":
                let ends = rest.split(separator: ">").compactMap { Int($0) }
                guard ends.count == 2 else { return unknownLayoutStep(command, argument) }
                document.moveBoardColumn(from: ends[0], to: ends[1])
            case "hide":
                document.hideBoardColumn(at: Int(rest) ?? -1)
            case "new":
                guard let columns = document.kanban?.columns, let index = Int(rest), columns.indices.contains(index) else { return unknownLayoutStep(command, argument) }
                document.createNote(inColumn: columns[index].id)
                try? await Task.sleep(for: .milliseconds(300))
                let note = vault?.openNote
                print("drive=bcolumn new=\(note?.item.path ?? "none") text=\(note.map { String(reflecting: $0.text) } ?? "")")
                return true
            case "drop":
                let ids = rest.components(separatedBy: ">").filter { !$0.isEmpty }
                guard ids.count == 2 else { return unknownLayoutStep(command, argument) }
                print("drive=bcolumn dropped=\(document.moveBoardColumn(ids[0], beside: ids[1], after: rest.contains(">>")))")
            default:
                return unknownLayoutStep(command, argument)
            }
            print("drive=bcolumn error=\(document.editError ?? "none") groupOrder=\(document.currentView?.groupOrder.map { $0.map(\.text) } ?? [])")
            if let table = document.table { printLayout(of: document, table: table) }
        default:
            return false
        }
        return true
    }

    private static func printLayout(of document: BaseDocument, table: BaseTable) {
        let layout = document.currentView?.layout ?? .init()
        print("drive=blayout type=\(document.layoutKind.rawValue) note=\(document.viewTypeNote ?? "none")")
        let type = document.layoutKind.rawValue
        print("drive=bsettings cardSize=\(layout.cardWidth) columnWidth=\(layout.kanbanColumnWidth) image=\(layout.image ?? "none") fit=\(layout.imageFitsInside ? "contain" : "cover") ratio=\(layout.coverAspectRatio(forType: type)) markers=\(layout.markers.rawValue) indent=\(layout.indentsProperties) separator=\(layout.listSeparator.debugDescription)")
        if let board = document.kanban {
            print("drive=bboard grouping=\(board.grouping) canEdit=\(board.canEdit)")
            for column in board.columns {
                print("drive=bcolumn \(BaseDocument.columnName(column)) id=\(column.id) cards=\(column.rows.map { cardText($0, table: table, document: document) })")
            }
            return
        }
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

    /// The setting `bsetting=KEY:VALUE` names, as the Views popover's control for KEY would pick it.
    private static func layoutSetting(_ argument: String) -> BaseFile.View.Layout.Setting? {
        let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let value = parts[1]
        switch parts[0] {
        case "cardSize": return Double(value).map { .cardSize($0) }
        case "columnWidth": return Double(value).map { .columnWidth($0) }
        case "imageAspectRatio": return Double(value).map { .imageAspectRatio($0) }
        case "image": return .image(value.isEmpty ? nil : value)
        case "imageFit": return ["cover", "contain"].contains(value) ? .imageFitsInside(value == "contain") : nil
        case "markers": return BaseFile.View.Layout.ListMarkers(rawValue: value).map { .markers($0) }
        case "indentProperties": return Bool(value).map { .indentsProperties($0) }
        case "separator": return .separator(value)
        default: return nil
        }
    }

    private static func unknownLayoutStep(_ command: String, _ argument: String) -> Bool {
        print("drive=error unknown step: \(command)=\(argument)")
        return false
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
