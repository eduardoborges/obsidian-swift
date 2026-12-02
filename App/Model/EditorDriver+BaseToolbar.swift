#if DEBUG
import AppKit
import VaultKit

/// Steps for the base toolbar, which go through the same `BaseDocument` methods as its popovers and the Base
/// menu. They work on the open base, or on the embed `bembed=` picked. Each prints the base's state afterwards
/// (`drive=bstate`), and an error line when a change failed.
///
/// - `bview=add:TYPE`, `dup`, `rename:NAME`, `type:TYPE`, `delete`, `move:FROM>TO`, `show:INDEX`
/// - `bsort=add:KEY`, `dir:POSITION:asc|desc`, `prop:POSITION:KEY`, `remove:POSITION`, `move:FROM>TO`
/// - `bgroup=by:KEY[:desc]`, `none`, `dir:asc|desc`, `manual`, `show:VALUE`, `hide:VALUE` (`null` for no value),
///   `move:FROM>TO`, `add:NAME`
/// - `bfilter=all|view:ACTION`, where ACTION is `add:PATH:EXPRESSION`, `group:PATH`, `set:PATH:EXPRESSION`,
///   `remove:PATH`, `conj:PATH:and|or|not` or `print`. PATH is item indexes joined by `.`, or `-` for the top group.
/// - `bcol=show:KEY`, `hide:KEY`, `move:FROM>TO`, `name:KEY:NAME`
/// - `blimit=N`, or `blimit=` for no limit
/// - `bsearch=TEXT` types in the search field
/// - `bcopyresults` runs the Results popover's Copy and prints both of its pasteboard types, `bcsv` prints what
///   Export CSV writes, and `bcsv=sheet` runs Export CSV… as the Results popover does, prints the window its save
///   sheet hangs off and cancels it
/// - `bnew` runs New and prints the note it opened, with its text
/// - `brownew` runs the table's New row, and `brownew=VALUE` a group's (`null` for no value). It prints the note
///   it made with its text, the cell being edited and the note open
/// - `browdelete=NAME` runs a row's Delete on the row of the note called NAME, as its trash button does, and
///   `browdelete=selected` runs Base › Delete Selected Notes. Each prints the rows left and the deletion it asks about
/// - `bpanel=NAME` opens a toolbar popover (`views`, `results`, `sort`, `group`, `filter`, `properties`), and
///   `bpanel=` closes it
/// - `bsource=on` shows the base's YAML source, as View › Show Base Source does, and `bsource=off` goes back to
///   the table. `bsource=append:TEXT` types TEXT at the end of the source, which `bsource=off` saves at once
/// - `bfile` prints the `.base` file, or a ```base block's code and whether it can change, `bstate` the view on screen
extension EditorDriver {
    static let baseToolbarSteps: Set = ["bview", "bsort", "bgroup", "bfilter", "bcol", "blimit", "bsearch", "bcopyresults", "bcsv", "bnew", "brownew", "browdelete", "bpanel", "bsource", "bfile", "bstate"]

    static func driveBaseToolbar(_ command: String, _ argument: String) async -> Bool {
        guard let document = baseTarget ?? vault?.openBase else {
            print("drive=error no base")
            return false
        }
        for _ in 0..<50 where document.table == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let parts = argument.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        let action = parts[0]
        let rest = parts.dropFirst().joined(separator: ":")

        switch command {
        case "bview":
            switch action {
            case "add": if let kind = BaseViewKind(rawValue: rest) { document.addView(kind) }
            case "dup": document.duplicateView()
            case "rename": document.renameView(to: rest)
            case "type": if let kind = BaseViewKind(rawValue: rest) { document.setViewType(kind) }
            case "delete": document.deleteView()
            case "move": move(rest, document.moveView)
            case "show": document.viewIndex = Int(rest) ?? 0
            default: return unknown(command, argument)
            }
        case "bsort":
            let position = Int(parts.count > 1 ? parts[1] : "") ?? 0
            switch action {
            case "add": document.addSort(rest)
            case "dir": document.setSortDirection(ascending: parts.last != "desc", at: position)
            case "prop": document.setSortProperty(parts.count > 2 ? parts[2] : "", at: position)
            case "remove": document.removeSort(at: position)
            case "move": move(rest, document.moveSort)
            default: return unknown(command, argument)
            }
        case "bgroup":
            let value: BaseValue = rest == "null" ? .null : .string(rest)
            switch action {
            case "by": document.setGroupBy(parts.count > 1 ? parts[1] : "", ascending: parts.count < 3 || parts[2] != "desc")
            case "none": document.setGroupBy(nil)
            case "dir": document.setGroupDirection(ascending: rest != "desc")
            case "manual": document.orderGroupsManually()
            case "show", "hide": document.setGroup(value, shown: action == "show")
            case "move": move(rest, document.moveGroup)
            case "add": document.addGroup(named: rest)
            default: return unknown(command, argument)
            }
        case "bfilter":
            guard driveFilters(argument, in: document) else { return unknown(command, argument) }
        case "bcol":
            switch action {
            case "show", "hide": document.setColumn(rest, shown: action == "show")
            case "move": move(rest, document.moveColumn)
            case "name": document.renameColumn(parts.count > 1 ? parts[1] : "", to: parts.count > 2 ? parts[2] : "")
            default: return unknown(command, argument)
            }
        case "blimit":
            document.setLimit(Int(argument))
        case "bsearch":
            document.searchText = argument
        case "bcopyresults":
            document.copyResults()
            let pasteboard = NSPasteboard.general
            print("drive=bcopyresults string=\((pasteboard.string(forType: .string) ?? "none").debugDescription)")
            print("drive=bcopyresults tabular=\((pasteboard.string(forType: .tabularText) ?? "none").debugDescription)")
        case "bcsv":
            guard argument == "sheet" else {
                print("drive=bcsv \((document.table?.csv ?? "none").debugDescription)")
                break
            }
            document.openPanel = .results
            try? await Task.sleep(for: .milliseconds(400))
            document.openPanel = nil
            document.exportCSV()
            try? await Task.sleep(for: .milliseconds(600))
            let window = NSApp.windows.first { $0.attachedSheet != nil }
            print("drive=bcsv sheet=\(window.map { "\(type(of: $0)) title=\($0.title.debugDescription) main=\($0.isMainWindow)" } ?? "none")")
            if let window, let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            return true
        case "bnew":
            vault?.createNote(inViewOf: document)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=bnew \(vault?.openNote?.item.path ?? "none") text=\((vault?.openNote?.text ?? "").debugDescription)")
            return true
        case "brownew":
            let groups = document.table?.groups ?? []
            let value: BaseValue? = argument.isEmpty ? nil : groups.first { argument == "null" ? $0.value.isEmpty : $0.value.text == argument }?.value
            guard argument.isEmpty || value != nil else {
                print("drive=error no group \(argument)")
                return false
            }
            let before = Set(vault?.tree.allFiles.map(\.path) ?? [])
            vault?.addRow(to: document, inGroup: value)
            var made: [String] = []
            for _ in 0..<30 {
                made = (vault?.tree.allFiles.map(\.path) ?? []).filter { !before.contains($0) }
                if let editing = document.editing, made.contains(editing.path) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let text = made.first.flatMap { path in vault?.root.flatMap { try? String(contentsOf: $0.appending(path: path), encoding: .utf8) } } ?? ""
            let editing = document.editing.map { "\($0.path)#\($0.key)" } ?? "none"
            print("drive=brownew made=\(made) text=\(text.debugDescription) editing=\(editing) open=\(vault?.openNote?.item.path ?? "none")")
            return true
        case "browdelete":
            if argument == "selected" {
                document.deleteSelectedRows()
            } else if let row = document.table?.rows.first(where: { $0.item.name == argument }) {
                document.delete([row])
            } else {
                print("drive=error no row \(argument)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(600))
            let asks = vault?.pendingDeletion.map { $0.items.map(\.path) } ?? []
            print("drive=browdelete rows=\(document.table?.rows.map(\.item.name) ?? []) asks=\(asks)")
            return true
        case "bpanel":
            document.openPanel = switch argument {
            case "views": .views
            case "results": .results
            case "sort": .sort
            case "group": .group
            case "filter": .filter
            case "properties": .properties
            default: nil
            }
            try? await Task.sleep(for: .milliseconds(400))
            return true
        case "bsource":
            if action == "append" {
                document.sourceSession?.text += rest.replacingOccurrences(of: "\\n", with: "\n")
                print("drive=bsource text=\((document.sourceSession?.text ?? "none").debugDescription)")
                return true
            }
            vault?.showsBaseSource = argument != "off"
            try? await Task.sleep(for: .milliseconds(400))
            print("drive=bsource \(vault?.showsBaseSource == true ? "on" : "off")")
            return true
        case "bfile":
            if case .codeBlock(let code) = document.source {
                print("drive=bfile block=\(code.debugDescription) writes=\(document.canWriteBase)")
                return true
            }
            print("drive=bfile \(((try? String(contentsOf: document.item.url, encoding: .utf8)) ?? "unreadable").debugDescription)")
            return true
        case "bstate":
            break
        default:
            return false
        }
        printState(of: document)
        return true
    }

    private static func driveFilters(_ argument: String, in document: BaseDocument) -> Bool {
        let parts = argument.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return false }
        let scope: BaseFilterScope = parts[0] == "all" ? .allViews : .view(document.viewIndex)
        let path = parts.count > 2 && parts[2] != "-" ? parts[2].split(separator: ".").compactMap { Int($0) } : []
        let last = parts.count > 3 ? parts[3] : ""
        switch parts[1] {
        case "add": document.addFilter(last, toGroup: path, scope: scope)
        case "group": document.addFilterGroup(toGroup: path, scope: scope)
        case "set": document.setFilter(last, at: path, scope: scope)
        case "remove": document.removeFilter(at: path, scope: scope)
        case "conj": if let conjunction = BaseFilterConjunction(rawValue: last) { document.setConjunction(conjunction, ofGroup: path, scope: scope) }
        case "print": print("drive=bfilter \(String(describing: document.filters(scope)))")
        default: return false
        }
        return true
    }

    private static func move(_ argument: String, _ action: (Int, Int) -> Void) {
        let numbers = argument.split(separator: ">").compactMap { Int($0) }
        if numbers.count == 2 { action(numbers[0], numbers[1]) }
    }

    private static func unknown(_ command: String, _ argument: String) -> Bool {
        print("drive=error unknown step: \(command)=\(argument)")
        return false
    }

    private static func printState(of document: BaseDocument) {
        let views = document.base?.views.map { "\($0.name)(\($0.type))" } ?? []
        let view = document.currentView
        let groups = document.table?.groups.map { $0.map { "\($0.value.isEmpty ? "∅" : $0.value.text)=\($0.rows.count)" } }
        print("drive=bstate views=\(views) shown=\(document.viewIndex) rows=\(document.table?.rows.map(\.item.name) ?? []) columns=\(document.table?.columns.map(\.key) ?? []) sort=\(view?.sort.map { "\($0.property) \($0.ascending ? "ASC" : "DESC")" } ?? []) groups=\(groups ?? []) limit=\(view?.limit.map(String.init) ?? "none")")
        if let note = document.viewTypeNote { print("drive=bstate note=\(note)") }
        if let error = document.editError { print("drive=edit-error \(error)") }
    }
}
#endif
