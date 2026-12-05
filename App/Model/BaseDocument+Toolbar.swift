import AppKit
import UniformTypeIdentifiers
import VaultKit

/// The popovers of a base's toolbar.
enum BasePanel: Hashable {
    case views, results, sort, group, filter, properties
}

/// The layouts a view can have, as Obsidian offers them.
enum BaseViewKind: String, CaseIterable, Identifiable {
    case table, cards, list, kanban

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .table: "tablecells"
        case .cards: "square.grid.2x2"
        case .list: "list.bullet"
        case .kanban: "rectangle.split.3x1"
        }
    }

    static func symbol(for type: String) -> String {
        BaseViewKind(rawValue: type)?.symbol ?? (type == "map" ? "map" : "questionmark.square.dashed")
    }
}

/// What the toolbar does. Every change goes into the `.base` file through the line writer and can be undone.
/// Each action is a method here, so the toolbar, the Base menu and `EditorDriver` share it.
extension BaseDocument {
    /// Whether the toolbar can change the base: it loaded, it parses, and it has somewhere to be written.
    var canChangeBase: Bool { canWriteBase && base != nil && loadError == nil }

    /// Whether a change has somewhere to go: a `.base` file, open on its own or embedded, or a ```base block in a note
    /// that the editor or reading view shows.
    var canWriteBase: Bool {
        switch source {
        case .file: true
        case .codeBlock: codeBlockWriter != nil
        }
    }

    var currentView: BaseFile.View? {
        base.flatMap { $0.views.indices.contains(viewIndex) ? $0.views[viewIndex] : nil }
    }

    /// Why the view on screen shows as a table, for a type this app doesn't draw.
    var viewTypeNote: String? {
        guard let type = currentView?.type, BaseViewKind(rawValue: type) == nil else { return nil }
        switch type {
        case "map": return "Map views need Obsidian's Maps plugin, so this one shows as a table."
        default: return "“\(type)” isn't a view type this app knows, so this view shows as a table."
        }
    }

    // MARK: Views

    func addView(_ kind: BaseViewKind) {
        let index = base?.views.count ?? 0
        changeBase("Add View", unsaved: "the view wasn't added", showing: index) {
            try BaseFileWriter.addingView(type: kind.rawValue, name: self.freeViewName(kind.title), to: $0)
        }
    }

    func duplicateView() {
        guard let view = currentView else { return }
        let index = viewIndex
        changeBase("Duplicate View", unsaved: "the view wasn't duplicated", showing: index + 1) {
            try BaseFileWriter.duplicatingView(index, as: self.freeViewName(view.name), in: $0)
        }
    }

    /// Renames the view on screen. As in Obsidian, the links that name it, like `![[Guias.base#Pendentes]]`, follow
    /// it. A ```base block's views have no links.
    func renameView(to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let oldName = currentView?.name, name != oldName else { return }
        let index = viewIndex
        // The rows the view made follow it, and go back when the rename fails.
        let made = madeRows
        madeRows[name] = madeRows.removeValue(forKey: oldName)
        query?.keptPaths = madeRows
        let renamed = changeBase("Rename View", unsaved: "the view wasn't renamed") { try BaseFileWriter.renamingView(index, to: name, in: $0) }
        if renamed == nil {
            madeRows = made
            query?.keptPaths = made
        }
        if renamed != nil, source == .file {
            if isEmbedded, let viewName, ViewLinkRewriter.names(viewName, view: oldName) {
                vault.keepUndoSteps(of: self)
            }
            vault.updateLinks(toView: oldName, of: item, renamedTo: name)
        }
    }

    func setViewType(_ kind: BaseViewKind) {
        guard currentView?.type != kind.rawValue else { return }
        let index = viewIndex
        changeBase("Change View Type", unsaved: "the view's type wasn't changed") {
            try BaseFileWriter.settingType(kind.rawValue, ofView: index, in: $0)
        }
    }

    /// A base keeps at least one view, which it opens on.
    var canDeleteView: Bool { (base?.views.count ?? 0) > 1 }

    func deleteView() {
        guard canDeleteView, let count = base?.views.count else { return }
        let index = viewIndex
        changeBase("Delete View", unsaved: "the view wasn't deleted", showing: min(index, count - 2)) {
            try BaseFileWriter.removingView(index, from: $0)
        }
    }

    /// Moves view `source` to `destination`, its index after the move. The view on screen stays on screen.
    func moveView(from source: Int, to destination: Int) {
        guard let count = base?.views.count, source != destination, (0..<count).contains(source), (0..<count).contains(destination) else { return }
        var order = Array(0..<count)
        order.insert(order.remove(at: source), at: destination)
        let shown = order.firstIndex(of: viewIndex)
        changeBase("Move View", unsaved: "the view wasn't moved", showing: shown) {
            try BaseFileWriter.movingView(source, to: destination, in: $0)
        }
    }

    /// `name`, or `name 2`, `name 3` and so on when a view already has it.
    private func freeViewName(_ name: String) -> String {
        let taken = Set(base?.views.map(\.name) ?? [])
        guard taken.contains(name) else { return name }
        var number = 2
        while taken.contains("\(name) \(number)") { number += 1 }
        return "\(name) \(number)"
    }

    // MARK: Sort

    func addSort(_ property: String) {
        let index = viewIndex
        changeBase("Add Sort", unsaved: "the sort wasn't saved") { try BaseFileWriter.addingSort(property, ascending: true, toView: index, of: $0) }
    }

    func setSortDirection(ascending: Bool, at position: Int) {
        let index = viewIndex
        changeBase("Change Sort", unsaved: "the sort wasn't saved") {
            try BaseFileWriter.settingSortDirection(ascending: ascending, at: position, inView: index, of: $0)
        }
    }

    func setSortProperty(_ property: String, at position: Int) {
        let index = viewIndex
        changeBase("Change Sort", unsaved: "the sort wasn't saved") {
            try BaseFileWriter.settingSortProperty(property, at: position, inView: index, of: $0)
        }
    }

    func removeSort(at position: Int) {
        let index = viewIndex
        changeBase("Remove Sort", unsaved: "the sort wasn't removed") { try BaseFileWriter.removingSort(at: position, inView: index, of: $0) }
    }

    func moveSort(from source: Int, to destination: Int) {
        let index = viewIndex
        changeBase("Move Sort", unsaved: "the sort wasn't saved") {
            try BaseFileWriter.movingSort(from: source, to: destination, inView: index, of: $0)
        }
    }

    // MARK: Groups

    /// Groups the view by `property`, or stops grouping it for `nil`.
    func setGroupBy(_ property: String?, ascending: Bool = true) {
        let index = viewIndex
        changeBase(property == nil ? "Remove Grouping" : "Group By", unsaved: "the grouping wasn't saved") {
            try BaseFileWriter.settingGroupBy(property, ascending: ascending, inView: index, of: $0)
        }
    }

    /// Sorting groups automatically drops the hand-made order, which `groupOrder` holds.
    func setGroupDirection(ascending: Bool) {
        guard let groupBy = currentView?.groupBy else { return }
        let index = viewIndex
        changeBase("Change Group Order", unsaved: "the grouping wasn't saved") {
            let text = try BaseFileWriter.settingGroupOrder(nil, inView: index, of: $0)
            return try BaseFileWriter.settingGroupBy(groupBy.property, ascending: ascending, inView: index, of: text)
        }
    }

    /// Orders the groups by hand, starting from every group the view has, in its current order.
    func orderGroupsManually() {
        guard currentView?.groupOrder == nil, let groups = allGroups else { return }
        let index = viewIndex
        changeBase("Order Groups Manually", unsaved: "the group order wasn't saved") {
            try BaseFileWriter.settingGroupOrder(groups.map(\.value), inView: index, of: $0)
        }
    }

    /// Shows or hides the group of `value`, which `groupOrder` matches by text. `.null` is the group of notes
    /// without a value.
    func setGroup(_ value: BaseValue, shown: Bool) {
        guard let order = currentView?.groupOrder else { return }
        let index = viewIndex
        let position = order.firstIndex { $0.sameGroup(as: value) }
        if shown {
            guard position == nil else { return }
            changeBase("Show Group", unsaved: "the group order wasn't saved") {
                try BaseFileWriter.addingGroup(value, inView: index, of: $0)
            }
        } else if let position {
            changeBase("Hide Group", unsaved: "the group order wasn't saved") {
                try BaseFileWriter.removingGroup(at: position, inView: index, of: $0)
            }
        }
    }

    func moveGroup(from source: Int, to destination: Int) {
        let index = viewIndex
        changeBase("Move Group", unsaved: "the group order wasn't saved") {
            try BaseFileWriter.movingGroup(from: source, to: destination, inView: index, of: $0)
        }
    }

    /// Adds a group no note has yet, so it shows before any does.
    func addGroup(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, currentView?.groupOrder?.contains(where: { $0.sameGroup(as: .string(name)) }) == false else { return }
        let index = viewIndex
        changeBase("Add Group", unsaved: "the group wasn't added") { try BaseFileWriter.addingGroup(.string(name), inView: index, of: $0) }
    }

    /// The values of every group, listed ones first, in their order, then the ones `groupOrder` hides. For the
    /// Group popover's list.
    var groupChoices: [BaseValue] {
        var values = currentView?.groupOrder ?? []
        for group in allGroups ?? [] where !values.contains(where: { $0.sameGroup(as: group.value) }) {
            values.append(group.value)
        }
        return values
    }

    // MARK: Filters

    func filters(_ scope: BaseFilterScope) -> BaseFilterItem? {
        // The text isn't observed, but `base` is, and it changes with each save, which redraws the popover.
        guard base != nil, let text = baseText else { return nil }
        return try? BaseFilterItem.filters(in: text, scope: scope)
    }

    /// The base's YAML as it is now, from the file or the code block. A base without views gets the view an embed shows
    /// for it, which a change writes first.
    private var baseText: String? {
        let text = switch source {
        case .file: try? String(contentsOf: item.url, encoding: .utf8)
        case .codeBlock(let code): BaseFile.yaml(ofCodeBlock: code)
        }
        return text.flatMap { try? withShownViews($0) }
    }

    func addFilter(_ expression: String, toGroup group: [Int], scope: BaseFilterScope) {
        changeBase("Add Filter", unsaved: "the filter wasn't added") {
            try BaseFileWriter.addingFilter(expression, toGroup: group, scope: scope, of: $0)
        }
    }

    func addFilterGroup(toGroup group: [Int], scope: BaseFilterScope) {
        changeBase("Add Filter Group", unsaved: "the filter group wasn't added") {
            try BaseFileWriter.addingFilterGroup(toGroup: group, scope: scope, of: $0)
        }
    }

    /// Replaces the condition at `item` with `expression`. With `old`, only while the condition there is still
    /// `old`: a row saves when it loses the keyboard, which can happen after its filter was removed and another
    /// one took its place.
    func setFilter(_ expression: String, at item: [Int], scope: BaseFilterScope, replacing old: String? = nil) {
        if let old, filters(scope)?.item(at: item) != .condition(old) { return }
        changeBase("Change Filter", unsaved: "the filter wasn't saved") {
            try BaseFileWriter.settingFilter(expression, at: item, scope: scope, of: $0)
        }
    }

    func removeFilter(at item: [Int], scope: BaseFilterScope) {
        changeBase("Remove Filter", unsaved: "the filter wasn't removed") {
            try BaseFileWriter.removingFilter(at: item, scope: scope, of: $0)
        }
    }

    func setConjunction(_ conjunction: BaseFilterConjunction, ofGroup group: [Int], scope: BaseFilterScope) {
        changeBase("Change Filter", unsaved: "the filter wasn't saved") {
            try BaseFileWriter.settingConjunction(conjunction, ofGroup: group, scope: scope, of: $0)
        }
    }

    // MARK: Properties

    /// Shows a column at the end of the view, or hides it.
    func setColumn(_ key: String, shown: Bool) {
        let index = viewIndex
        if shown {
            changeBase("Show Property", unsaved: "the column wasn't added") { try BaseFileWriter.addingColumn(key, toView: index, of: $0) }
        } else {
            changeBase("Hide Property", unsaved: "the column wasn't hidden") { try BaseFileWriter.removingColumn(key, fromView: index, of: $0) }
        }
    }

    /// Moves a column, by its place in the view's `order`.
    func moveColumn(from source: Int, to destination: Int) {
        let index = viewIndex
        changeBase("Move Property", unsaved: "the column wasn't moved") {
            try BaseFileWriter.movingColumn(from: source, to: destination, inView: index, of: $0)
        }
    }

    /// Sets the name a column's header shows. An empty name, or the column's own key, goes back to the default.
    func renameColumn(_ key: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != base?.title(for: key) else { return }
        let plainKey = key.split(separator: ".").last.map(String.init) ?? key
        let displayName = name.isEmpty || name == plainKey ? nil : name
        changeBase("Rename Property", unsaved: "the name wasn't saved") {
            try BaseFileWriter.settingDisplayName(displayName, forColumn: key, in: $0)
        }
    }

    // MARK: Results

    /// Shows at most `limit` rows, or all of them for `nil`.
    func setLimit(_ limit: Int?) {
        guard limit != currentView?.limit else { return }
        let index = viewIndex
        changeBase("Change Limit", unsaved: "the limit wasn't saved") { try BaseFileWriter.settingLimit(limit, inView: index, of: $0) }
    }

    /// Puts the rows on the pasteboard twice: as tab-separated values for spreadsheets, and as a Markdown table
    /// for notes.
    func copyResults() {
        guard let table else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .tabularText], owner: nil)
        pasteboard.setString(table.markdownTable, forType: .string)
        pasteboard.setString(table.tabSeparated, forType: .tabularText)
    }

    /// Saves the rows on screen as a CSV file where the user picks.
    func exportCSV() {
        guard let table else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = [item.name, shownViewName].compactMap(\.self).joined(separator: " - ") + ".csv"
        let text = table.csv
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                self?.editError = "Couldn't export the CSV: \(error.localizedDescription)"
            }
        }
        // The main window, since the key one can be the Results popover, which closes under the sheet. A popover
        // never becomes the main window. While the app isn't active there's no main window, so the sheet goes on
        // the first window that could be main.
        if let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            panel.beginSheetModal(for: window, completionHandler: save)
        } else {
            save(panel.runModal())
        }
    }
}
