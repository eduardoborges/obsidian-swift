import Foundation
import Observation
import VaultKit

/// An open base: the table for the selected view, and the cell being edited. An edit goes straight into
/// the note's frontmatter, where Obsidian keeps properties, so Obsidian sees the same change.
///
/// A base can also show inside a note, embedded as `![[Guias.base#Pendentes]]` or written out in a ```base
/// block. As in Obsidian, an embed changes its base the way the base's own window does. The embed of a file writes the
/// `.base` file. A code block writes its code into the note, through the editor or reading view that shows the note.
@Observable
final class BaseDocument {
    struct Cell: Hashable {
        let path: String
        let key: String
    }

    /// Where the base's YAML comes from.
    enum Source: Equatable {
        /// The `.base` file `item` names.
        case file
        /// The text of a ```base block in `item`, the note around it, as the note holds it now.
        case codeBlock(String)
    }

    /// The `.base` file, or the note that holds the code block.
    let item: VaultItem
    private(set) var source: Source
    /// Writes a code block's changes into the note around it. `nil` where the note can't take them, as in an embedded
    /// note, and then the block can't change.
    var codeBlockWriter: CodeBlockWriter?
    /// The file `this` stands for in formulas and filters: the base itself when it's open on its own, or the
    /// note it shows in.
    let thisPath: String
    /// The view an embed names after `#`. Without one, the base starts on its first view.
    let viewName: String?
    /// Shown inside a note rather than on its own.
    var isEmbedded: Bool { thisPath != item.path || source != .file }
    /// A view asked for by name before the base had loaded, to show once it has.
    private var requestedView: String?
    /// Why the embed shows another view than the one it names.
    private(set) var viewProblem: String?
    private(set) var base: BaseFile? {
        didSet {
            // A formula draft catches up with the file, so the editor shows what's there now.
            if let base { for target in formulaDrafts.keys { formulaDrafts[target]?.rebase(on: base) } }
            formulaSources = base.map { base in
                base.formulas.keys.reduce(into: [:]) { sources, key in sources[key] = base.sourceProperty(ofFormula: key) }
            } ?? [:]
        }
    }
    /// The property each formula is worked out from, for the formulas that read only one. A double-click on such a
    /// formula's cell edits that property. See `BaseDocument+FormulaSources`.
    private(set) var formulaSources: [String: String] = [:]
    /// The type of each property in `formulaSources`, worked out with the table.
    private(set) var sourceTypes: [String: PropertyType] = [:]
    private(set) var table: BaseTable?
    /// The board a kanban view shows, worked out with the table. See `BaseDocument+Layouts`.
    private(set) var kanban: BaseKanban?
    private(set) var loadError: String?
    var viewIndex = 0 {
        didSet {
            guard viewIndex != oldValue else { return }
            // The card that had the keyboard was on the other view's board.
            focusedCard = nil
            // Obsidian draws new numbers for `random()` each time a view loads.
            query?.drawRandomNumbers()
            updateTable()
        }
    }

    /// The cell being edited and its text. They live here rather than in the cell, so a reload of the
    /// table while you type doesn't throw the text away.
    private(set) var editing: Cell?
    var draft = ""
    /// The note the table's New row made. Its first cell starts editing once a load brings the row in.
    @ObservationIgnored var rowToEdit: String? {
        didSet { if let rowToEdit, let view = shownViewName { madeRows[view, default: []].insert(rowToEdit) } }
    }
    /// Every note the New row made while the base is open, by the name of the view that made it. They stay in that
    /// view until the base closes, even before they have the values its filters ask for.
    @ObservationIgnored var madeRows: [String: Set<String>] = [:]
    /// Why the last edit didn't reach the note. Shown above the table until the next edit.
    var editError: String?
    /// The toolbar's search. It narrows the rows on screen and isn't saved, as in Obsidian.
    var searchText = "" {
        didSet { if searchText != oldValue { updateTable() } }
    }
    /// The toolbar popover that's open, which the Base menu can open too.
    var openPanel: BasePanel? {
        didSet { if openPanel != nil, openPanel != oldValue { columnChoices = availableColumns() } }
    }
    /// The columns the toolbar's pickers offer, read when a popover opens.
    private(set) var columnChoices: [String] = []
    /// A setting whose slider is being dragged, which the layout shows before it's saved. See `shownLayout`.
    var layoutPreview: BaseFile.View.Layout.Setting?
    /// The property separator typed in the Views popover and not saved yet, with the view it's for. See
    /// `saveSeparatorDraft`.
    @ObservationIgnored var separatorDraft: (view: Int, text: String)?
    /// See `VaultModel.keepUndoSteps(of:)`.
    @ObservationIgnored var keepsUndoStepsWhenClosed = false
    @ObservationIgnored private var isClosed = false
    /// Shows the alert that renames the view on screen.
    var isRenamingView = false
    /// Goes up each time Base › Search Rows asks the toolbar's search field for the keyboard.
    var searchFocusRequest = 0
    /// The type of each column of the view on screen, which a search doesn't change. See `BaseTable.columnTypes`.
    var columnTypes: [String: PropertyType] {
        table?.columnTypes ?? [:]
    }
    /// The cell the keyboard is on and the cells selected with it, by place in the table, as Obsidian keeps
    /// them. See `BaseDocument+Selection`.
    var selection: BaseCellSelection?
    /// Groups folded shut, by `BaseTable.Group.id`. The keyboard skips their rows.
    var foldedGroups: Set<String> = [] {
        didSet { selection = selection.flatMap { $0.fitted(to: tableShape) } }
    }
    /// Goes up each time something, like the driver, asks the table to take the keyboard.
    var tableFocusRequest = 0
    /// The vault's notes and tags for the suggestions of the cell being edited, and the index generation they
    /// were read at. See `BaseDocument+Completion`.
    var completionCatalog: (generation: Int, catalog: LinkCompletionCatalog)?

    /// Read by the extensions too, such as the suggestions, which link to notes as the vault resolves them.
    unowned let vault: VaultModel
    /// Read by the table's extensions, such as a summary's preview.
    private(set) var query: BaseQuery?
    private var declaredTypes: [String: PropertyType] = [:]
    /// Notes written while a load was reading the vault. That load may have read them before the write,
    /// so it reads them again when it finishes, or the table would show the old value.
    private var writesDuringLoads: [(serial: Int, item: VaultItem)] = []
    private var writeSerial = 0
    private var runningLoads = 0
    #if DEBUG
    /// Lets `EditorDriver` hold a load open, to check an edit made in the meantime.
    var debugLoadDelay: Duration = .zero
    #endif

    /// A `.base` file open on its own.
    convenience init(item: VaultItem, vault: VaultModel) {
        self.init(item: item, source: .file, thisPath: item.path, viewName: nil, vault: vault)
    }

    /// A `.base` file embedded in the note at `notePath`, showing the view named `view`.
    convenience init(embedding item: VaultItem, view: String?, in notePath: String, vault: VaultModel) {
        self.init(item: item, source: .file, thisPath: notePath, viewName: view, vault: vault)
    }

    /// A ```base block in `note` that changes through `writer`.
    convenience init(codeBlock yaml: String, in note: VaultItem, writer: CodeBlockWriter?, vault: VaultModel) {
        self.init(item: note, source: .codeBlock(yaml), thisPath: note.path, viewName: nil, codeBlockWriter: writer, vault: vault)
    }

    private init(item: VaultItem, source: Source, thisPath: String, viewName: String?, codeBlockWriter: CodeBlockWriter? = nil, vault: VaultModel) {
        self.item = item
        self.source = source
        self.thisPath = thisPath
        self.viewName = viewName
        self.codeBlockWriter = codeBlockWriter
        self.vault = vault
    }

    func load() async {
        runningLoads += 1
        defer {
            runningLoads -= 1
            if runningLoads == 0 { writesDuringLoads.removeAll() }
        }
        let startSerial = writeSerial

        // The index reads only the notes that changed since it last saw them, off the main thread.
        let records = await vault.index.records(for: vault.tree.allFiles)
        #if DEBUG
        try? await Task.sleep(for: debugLoadDelay)
        #endif

        // Read after the notes, so a change to the base made in the meantime is in it.
        var base: BaseFile
        do {
            switch source {
            case .file: base = try BaseFile.parse(try String(contentsOf: item.url, encoding: .utf8))
            case .codeBlock(let yaml): base = try BaseFile.parse(codeBlock: yaml)
            }
        } catch let error as BaseError {
            loadError = error.message
            return
        } catch {
            loadError = error.localizedDescription
            return
        }

        // An embed shows a base without views as the table Obsidian shows for it, and its first change writes that
        // view. A base open on its own shows Add View instead.
        if isEmbedded {
            base = base.withDefaultView()
        }
        declaredTypes = vault.root.map(PropertyType.declared(inVault:)) ?? [:]
        // The view on screen, so a reload stays on it even when the views move around in the file.
        let shownView = shownViewName
        // Undo of Rename View, in the note around a ```base block or in the file on disk, gives the view its rows back.
        if let previous = self.base {
            madeRows = previous.keptPaths(madeRows, movedTo: base)
        }
        self.base = base
        let query = BaseQuery(
            base: base, basePath: item.path, records: records, resolver: vault.resolver, types: declaredTypes, thisPath: thisPath
        )
        // Reading the notes again, after an edit or when the app comes back to the front, isn't loading the view.
        if let previous = self.query {
            query.keepRandomNumbers(of: previous)
        }
        query.keptPaths = madeRows
        for write in writesDuringLoads where write.serial > startSerial {
            query.replace(BaseRecord.load(write.item))
        }
        self.query = query
        if let requested = requestedView, let index = base.viewIndex(named: requested) {
            viewIndex = index
        } else if let shownView {
            viewIndex = base.viewIndex(following: shownView, at: viewIndex) ?? min(viewIndex, max(base.views.count - 1, 0))
        } else {
            viewIndex = viewName.flatMap(base.viewIndex(named:)) ?? min(viewIndex, max(base.views.count - 1, 0))
        }
        requestedView = nil
        viewProblem = viewName.flatMap { name in
            guard !base.views.isEmpty, base.viewIndex(named: name) == nil else { return nil }
            return "This base has no view named exactly “\(name)”, so Obsidian shows an error here. This shows “\(base.views[viewIndex].name)” instead."
        }
        loadError = nil
        updateTable()
    }

    /// The block's code changed in the note, by Undo or by typing in the block, so the base loads again on the view it
    /// shows. A change this document wrote is already on screen.
    func codeDidChange(_ code: String) {
        guard case .codeBlock(let current) = source, current.trimmingTrailingLineBreaks != code.trimmingTrailingLineBreaks else { return }
        source = .codeBlock(code)
        Task { await load() }
    }

    /// Shows the view named `name`, as opening a base from an embed does. Before the base has loaded, it shows once
    /// it has.
    func showView(named name: String) {
        guard let base else {
            requestedView = name
            return
        }
        if let index = base.viewIndex(named: name) {
            viewIndex = index
        }
    }

    /// The name of the view on screen.
    var shownViewName: String? {
        base.flatMap { $0.views.indices.contains(viewIndex) ? $0.views[viewIndex].name : nil }
    }

    private func updateTable() {
        guard let base, let query, base.views.indices.contains(viewIndex) else {
            table = nil
            kanban = nil
            return
        }
        let view = base.views[viewIndex]
        let table = query.table(for: view, search: searchText)
        kanban = view.type == BaseViewKind.kanban.rawValue ? board(for: view, table: table, query: query) : nil
        self.table = table
        // Worked out here and not in each cell: a property with no column and no entry in `types.json` gets its type
        // by reading every note.
        sourceTypes = Dictionary(uniqueKeysWithValues: Set(formulaSources.values).compactMap { key in propertyType(of: key).map { (key, $0) } })
        // The keyboard stays where it was, as in Obsidian, even when an edit moves the row it was on.
        selection = selection.flatMap { $0.fitted(to: tableShape) }
        editNewRow()
    }

    /// Every column a view can show: the notes' properties, the base's formulas, then the file fields.
    private func availableColumns() -> [String] {
        let formulas = (base?.formulas.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } ?? []).map { "formula." + $0 }
        return (query?.propertyKeys() ?? []) + formulas + Self.fileColumns
    }

    /// Every group of the view on screen, in `groupBy`'s order: the ones `groupOrder` hides too, and the ones
    /// the limit or the search leave out.
    var allGroups: [BaseTable.Group]? {
        guard let query, base?.views.indices.contains(viewIndex) == true, var view = base?.views[viewIndex] else { return nil }
        view.groupOrder = nil
        view.limit = nil
        return query.table(for: view).groups
    }

    static let fileColumns = ["file.name", "file.path", "file.folder", "file.ext", "file.size", "file.ctime", "file.mtime", "file.tags", "file.links"]

    /// The type of the values in a column, for the toolbar's sort labels and filter operators: as the table
    /// worked it out, as the vault declares it, or as most notes have it.
    func propertyType(of key: String) -> PropertyType? {
        if let type = columnTypes[key] ?? declaredTypes[key] { return type }
        switch key {
        case "file.size": return .number
        case "file.ctime", "file.mtime": return .dateTime
        case "file.tags": return .tags
        case "file.links": return .list
        default: break
        }
        guard !key.hasPrefix("file."), !key.hasPrefix("formula."), let query else { return nil }
        return query.inferredType(of: key)
    }

    // MARK: Editing

    /// Note properties can be edited when the app can write them back exactly. Formulas and file info
    /// are worked out by the base.
    func isEditable(_ value: BaseValue, column: BaseTable.Column, row: BaseTable.Row) -> Bool {
        canWrite(row, column) && value.survivesEditing(forKey: column.key)
    }

    /// Whether a paste or a clear can replace a cell's whole value. Unlike editing the cell's text, that doesn't
    /// need the value to read back the same.
    func canWrite(_ row: BaseTable.Row, _ column: BaseTable.Column) -> Bool {
        column.isProperty && canWrite(row, property: column.key)
    }

    /// Whether the app can write property `key` into the row's note.
    func canWrite(_ row: BaseTable.Row, property key: String) -> Bool {
        row.item.kind == .note && !row.readOnlyKeys.contains(key)
            // The note open in the window, as around an embed, has unsaved typing that a write would run into.
            && row.item.path != vault.openNote?.item.path
    }

    func isEditable(_ cell: Cell) -> Bool {
        guard let (row, column) = locate(cell), let value = value(of: cell) else { return false }
        return isEditable(value, column: column, row: row)
    }

    func beginEditing(_ cell: Cell) {
        guard isEditable(cell) else { return }
        startEditing(cell)
    }

    /// Opens the cell's field on the text of the value it edits, which for a formula is its property's.
    func startEditing(_ cell: Cell) {
        guard editing != cell else { return }
        leaveEditedCell()
        editing = cell
        draft = editedValue(of: cell)?.editingText ?? ""
    }

    /// Saves the typed text. When it doesn't fit the column's type, the cell stays open and the error says
    /// why, so nothing is written as the wrong type.
    @discardableResult
    func commitEdit() -> Bool {
        guard let cell = editing else { return true }
        guard draft != editedValue(of: cell)?.editingText ?? "" else {
            editing = nil
            return true
        }
        guard let key = editedProperty(of: cell) else {
            editing = nil
            editError = "The formula no longer reads a single property, so the edit wasn't saved."
            return true
        }
        do {
            let value = try (editingType(of: cell) ?? .text).value(from: draft)
            editing = nil
            write([(Cell(path: cell.path, key: key), value)], actionName: "Edit Cell")
            return true
        } catch {
            editError = error.message
            return false
        }
    }

    /// Moving to another cell saves the one being edited. Text that doesn't fit its column is dropped, and the
    /// error says why.
    func leaveEditedCell() {
        if editing != nil, !commitEdit() {
            editing = nil
        }
    }

    func cancelEdit() {
        editing = nil
        editError = nil
    }

    /// A date picked in the cell being edited. It waits in the draft like typed text, so Escape lets it go and
    /// saving it is one step for Undo, however many dates were tried.
    func pickDate(_ date: Date) {
        guard let editing, let type = editingType(of: editing) else { return }
        draft = type.editingText(for: date)
    }

    /// Checkboxes change on click, with no text field.
    func toggle(_ cell: Cell) {
        guard isEditable(cell) else { return }
        let isOn = value(of: cell) == .bool(true)
        write([(cell, .bool(!isOn))], actionName: isOn ? "Uncheck" : "Check")
    }

    /// Writes `values` into their notes' frontmatter, as one step that Undo takes back under `actionName`. `nil`
    /// takes the property out of the note. Each note is read again instead of trusting the table, so a change made
    /// in Obsidian since the table loaded survives, and a note that changes in between isn't written.
    func write(_ values: [(cell: Cell, value: BaseValue?)], actionName: String) {
        var steps: [CellWriteStep] = []
        var errors: [String] = []
        let paths = values.map(\.cell.path).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for path in paths {
            guard let note = table?.rows.first(where: { $0.item.path == path })?.item else { continue }
            do {
                let snapshot = try NoteStore.load(note.url)
                let text = values.filter { $0.cell.path == path }.reduce(snapshot.text) { text, write in
                    write.value.map { PropertyWriter.setting(write.cell.key, to: $0, in: text, as: propertyType(of: write.cell.key)) }
                        ?? PropertyWriter.removing(write.cell.key, in: text)
                }
                if text != snapshot.text {
                    let written = try NoteStore.save(text, to: note.url, replacing: snapshot)
                    steps.append(CellWriteStep(note: note, before: snapshot, after: written))
                    noteWritten(note)
                }
            } catch {
                errors.append(Self.message(for: error, writing: note, action: "the edit wasn't saved"))
            }
            query?.replace(BaseRecord.load(note))
        }
        if !steps.isEmpty {
            vault.didWriteFile()
            registerUndo(actionName, restoring: steps)
        }
        editError = errors.first
        updateTable()
    }

    /// A note a cell edit wrote, with its bytes from before the edit, which Undo writes back, and from after it,
    /// which still have to be on disk for Undo to run.
    private struct CellWriteStep {
        let note: VaultItem
        let before: NoteSnapshot
        let after: NoteSnapshot

        var reversed: CellWriteStep { CellWriteStep(note: note, before: after, after: before) }
    }

    private func registerUndo(_ actionName: String, restoring steps: [CellWriteStep]) {
        undoManager?.registerUndo(withTarget: self) { document in
            document.restore(steps, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    /// Writes each note back as it was. A note changed since stays as it is, and the error says so. Undoing
    /// registers the way back for the notes it wrote, which is what Redo runs.
    private func restore(_ steps: [CellWriteStep], actionName: String) {
        let undone = undoManager?.isRedoing == true ? "redone" : "undone"
        var restored: [CellWriteStep] = []
        var errors: [String] = []
        for step in steps {
            do {
                let written = try NoteStore.save(step.before, to: step.note.url, replacing: step.after)
                restored.append(CellWriteStep(note: step.note, before: step.after, after: written))
                noteWritten(step.note)
            } catch {
                errors.append(Self.message(for: error, writing: step.note, action: "“\(actionName)” wasn't \(undone) there"))
            }
            query?.replace(BaseRecord.load(step.note))
        }
        if !restored.isEmpty {
            vault.didWriteFile()
            registerUndo(actionName, restoring: restored)
        }
        editError = errors.first
        updateTable()
    }

    /// A load running now may have read the note before this write, so it reads the note again when it ends.
    private func noteWritten(_ note: VaultItem) {
        writeSerial += 1
        if runningLoads > 0 {
            writesDuringLoads.append((writeSerial, note))
        }
    }

    private static func message(for error: Error, writing note: VaultItem, action: String) -> String {
        switch error {
        case NoteStoreError.changedOnDisk:
            "“\(note.name)” changed on disk while saving, so \(action). The table now shows the note as it is."
        case NoteStoreError.notUTF8:
            "“\(note.name)” isn't UTF-8 text, so it can't be edited."
        default:
            "Couldn't save “\(note.name)”: \(error.localizedDescription)"
        }
    }

    // MARK: Summaries

    /// The summaries that fit a column's type, then the ones the base defines itself. One the base defines
    /// with a built-in name takes the built-in's place.
    func summaryChoices(for column: BaseTable.Column) -> [String] {
        let typed: [String] = switch columnTypes[column.key] {
        case .number: ["Sum", "Average", "Median", "Min", "Max", "Range", "Stddev"]
        case .date, .dateTime: ["Earliest", "Latest", "Range"]
        case .checkbox: ["Checked", "Unchecked"]
        default: []
        }
        var seen: Set<String> = []
        return (typed + ["Empty", "Filled", "Unique"] + (base?.summaries.keys.sorted() ?? [])).filter { seen.insert($0).inserted }
    }

    /// Picks the summary under a column, or removes it with `nil`. The choice is saved in the `.base`
    /// file, where Obsidian keeps it too.
    func setSummary(_ name: String?, forColumn key: String) {
        changeBase("Change Summary", unsaved: "the summary wasn't saved") {
            try BaseFileWriter.settingSummary(name, forColumn: key, inView: viewIndex, of: $0)
        }
    }

    // MARK: Formulas

    /// The formula column an editor works on, or a new one.
    enum FormulaTarget: Hashable {
        case new
        case formula(String)

        var key: String? {
            if case .formula(let key) = self { key } else { nil }
        }
    }

    /// The formula whose editor is open.
    private(set) var formulaEditor: FormulaTarget?
    /// Formulas being edited. A draft stays after its editor closes when it can't be saved yet, so the
    /// editor shows it again, error and all. Only Cancel throws it away.
    var formulaDrafts: [FormulaTarget: BaseFormulaEdit] = [:]
    /// The column whose Add Summary editor is open, and the summaries being defined, by column. See
    /// `BaseDocument+Table`.
    var summaryEditor: String?
    var summaryDrafts: [String: SummaryDraft] = [:]
    /// The kanban card with the keyboard, by path, which Base › Move Card to Column moves.
    var focusedCard: String?
    /// The column whose Resize Column… alert is up.
    var columnToResize: String?
    /// The properties of the base's notes, for the editor's suggestions. Read when the editor opens.
    private var formulaPropertyKeys: [String] = []

    var canEditFormulas: Bool { canChangeBase && base?.views.isEmpty == false && table != nil }

    func openFormulaEditor(_ target: FormulaTarget) {
        guard let base, let query, canEditFormulas, formulaEditor != target else { return }
        if formulaEditor != nil {
            closeFormulaEditor()
        }
        if editing != nil, !commitEdit() {
            editing = nil
        }
        if formulaDrafts[target] == nil {
            formulaDrafts[target] = BaseFormulaEdit(target.key, in: base)
        }
        formulaPropertyKeys = query.propertyKeys()
        formulaEditor = target
    }

    /// Save, or Return. The editor stays open when the base can't be written, so nothing typed is lost.
    func saveFormula() {
        guard let target = formulaEditor, let draft = formulaDrafts[target], draft.canSave else { return }
        // Cleared before writing: Return can reach both the field and the default button, and the second
        // call then finds nothing to save.
        formulaDrafts[target] = nil
        if writeFormula(draft) {
            formulaEditor = nil
        } else {
            formulaDrafts[target] = draft
        }
    }

    /// Cancel, or Escape: the draft goes and the formula stays as saved.
    func cancelFormula() {
        guard let target = formulaEditor else { return }
        formulaDrafts[target] = nil
        formulaEditor = nil
    }

    /// Closes the editor the way a click outside it does: the formula is saved when it can be, and
    /// otherwise its draft waits for the editor to open again.
    func closeFormulaEditor() {
        guard let target = formulaEditor else { return }
        formulaEditor = nil
        guard let draft = formulaDrafts[target] else { return }
        if !draft.hasChanges {
            formulaDrafts[target] = nil
        } else if draft.canSave {
            formulaDrafts[target] = nil
            if !writeFormula(draft) {
                formulaDrafts[target] = draft
            }
        }
    }

    /// What the draft gives for the rows at `paths`, run as the formula it will be saved as.
    func formulaPreview(_ draft: BaseFormulaEdit, rows paths: [String]) -> FormulaPreview? {
        guard let base, let query else { return nil }
        return query.preview(draft.expression, key: draft.key ?? base.newFormulaKey(for: draft.name), rows: paths)
    }

    /// Completions for the end of an expression typed outside the formula editor, as in a filter.
    func expressionSuggestions(for text: String) -> [FormulaCompletion] {
        if formulaPropertyKeys.isEmpty, let query {
            formulaPropertyKeys = query.propertyKeys()
        }
        return formulaSuggestions(for: text, editing: .new)
    }

    /// Completions for the end of `text`. The formula being edited isn't offered, since it can't use itself.
    func formulaSuggestions(for text: String, editing target: FormulaTarget) -> [FormulaCompletion] {
        guard let base else { return [] }
        let formulas = base.formulas.keys.filter { $0 != target.key }.sorted()
        let names = Dictionary(uniqueKeysWithValues: formulas.compactMap { key in base.displayNames["formula." + key].map { (key, $0) } })
        return FormulaCompletion.suggestions(for: text, properties: formulaPropertyKeys, formulas: formulas, formulaNames: names)
    }

    /// Removes a formula, its column in every view, and the summaries, sorts and groupings that name it.
    /// Undo brings it all back, so nothing asks first. Formulas and filters that use it stay as written, and
    /// the error line says which ones.
    func deleteFormula(_ key: String) {
        let title = base?.title(for: "formula." + key) ?? key
        guard let base = changeBase("Delete Formula", unsaved: "the formula wasn't deleted", {
            try BaseFileWriter.removingFormula(key, from: $0)
        }) else { return }
        let formulas = base.formulas(using: key).map { "“\(base.title(for: "formula." + $0))”" }
        let filters = base.filters(using: key)
        let users = formulas + (filters.base ? ["the base's filters"] : []) + filters.views.map { "the filters of “\(base.views[$0].name)”" }
        guard !users.isEmpty else { return }
        // The app's text is in English, so the list is too, whatever the Mac's language.
        let list = users.formatted(.list(type: .and).locale(Locale(identifier: "en")))
        let refer = users.count == 1 && !formulas.isEmpty ? "refers" : "refer"
        editError = list.prefix(1).uppercased() + list.dropFirst() + " still \(refer) to “\(title)”, which is gone now. Undo brings it back."
    }

    /// Writes the formula into the `.base` file and shows it, as `setSummary` does with a summary.
    private func writeFormula(_ edit: BaseFormulaEdit) -> Bool {
        if !edit.hasChanges { return true }
        return changeBase(edit.key == nil ? "Add Formula" : "Edit Formula", unsaved: "the formula wasn't saved") {
            try BaseFileWriter.saving(edit, inView: viewIndex, of: $0)
        } != nil
    }

    // MARK: Source

    /// The `.base` file's text while View › Show Base Source shows it. It saves as you type, like a note.
    private(set) var sourceSession: NoteSession?

    /// Reads the file for the source editor. A formula left in its editor is saved first, so the source starts
    /// from the file with it, and a later save of the formula can't run into what's typed in the source.
    func openSource() throws {
        guard sourceSession == nil else { return }
        closeFormulaEditor()
        let session = try NoteSession(item: item)
        session.onSave = { [weak vault = self.vault] in vault?.didWriteFile() }
        sourceSession = session
    }

    /// Saves what's typed in the source, or keeps it in a conflicted copy beside the file when that can't be
    /// saved, as closing a note does. Returns the copy's URL when it writes one.
    @discardableResult
    func closeSource() -> URL? {
        guard let session = sourceSession else { return nil }
        sourceSession = nil
        return session.close()
    }

    // MARK: Changing the base file

    /// The window's undo manager, handed over by `BaseView`. The formula editor can't supply it, since its
    /// popover is a window with an undo manager of its own.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// Where the last undo or redo changed the table, for `BaseView` to scroll to. Each one is new, so
    /// undoing twice in the same place scrolls both times.
    struct Revealed: Equatable {
        let location: BaseFile.ChangeLocation
        let id = UUID()
    }

    private(set) var revealed: Revealed?

    /// The window moves on to another file. The formula being edited is saved when it can be, and Undo
    /// forgets this base's changes: it doesn't keep the document alive, and the window no longer shows it.
    func close() {
        isClosed = true
        // A view renamed from the embed rewrote the embed's own link, which put another embed in its place. The rename's
        // Undo step stays, so Undo can take back the rename and the link together.
        if keepsUndoStepsWhenClosed {
            closeFormulaEditor()
            return
        }
        // Let go of Undo before the formula is saved. A step registered and then removed in the same event
        // leaves an empty Undo item behind in the Edit menu.
        let undoManager = undoManager
        self.undoManager = nil
        closeFormulaEditor()
        undoManager?.removeAllActions(withTarget: self)
    }

    func removeUndoSteps() {
        undoManager?.removeAllActions(withTarget: self)
    }

    /// Reads the base, writes `change` into it and shows the base as written. A `.base` file is saved to disk, and Undo
    /// can put it back under `actionName`. A code block is changed in the note, and the note's Undo takes it back.
    /// Returns the new base, or `nil` with `editError` saying why. `unsaved` ends the message when the base changed in
    /// the meantime. `view` is the view to show afterwards when the change decides it, as adding a view does.
    @discardableResult
    func changeBase(_ actionName: String, unsaved: String, showing view: Int? = nil, _ change: (String) throws -> String) -> BaseFile? {
        guard query != nil, canWriteBase else { return nil }
        // The separator typed in the Views popover goes in first, before this change can move or delete its view.
        saveSeparatorDraft()
        if case .codeBlock(let code) = source {
            return changeCodeBlock(code, actionName, unsaved: unsaved, showing: view, change)
        }
        let shownBefore = viewIndex
        do {
            let snapshot = try NoteStore.load(item.url)
            let text = try change(try withShownViews(snapshot.text))
            if text != snapshot.text {
                let written = try NoteStore.save(text, to: item.url, replacing: snapshot)
                vault.didWriteFile()
                registerUndo(actionName, restoring: snapshot, over: written, views: view.map { ViewChoice(undo: shownBefore, redo: $0) })
            }
            let base = try BaseFile.parse(text)
            // A formula deleted from the Base menu may show only in another view. Nothing scrolls, since an edit
            // made from the table is already in sight, and scrolling could pull another editor's column away.
            show(base, in: view ?? (try? BaseFile.parse(snapshot.text))?.location(ofChangeTo: base, preferring: viewIndex)?.view)
            editError = nil
            return base
        } catch NoteStoreError.changedOnDisk {
            editError = "The base changed on disk while saving, so \(unsaved)."
        } catch let error as BaseError {
            editError = error.message
        } catch {
            editError = "Couldn't save the base: \(error.localizedDescription)"
        }
        return nil
    }

    /// Writes `change` into a ```base block's code through the note around it, so the note's Undo takes it back along
    /// with its typing. For a code block, `item` is that note, and only the editor or reading view showing it writes it.
    private func changeCodeBlock(
        _ code: String, _ actionName: String, unsaved: String, showing view: Int?, _ change: (String) throws -> String
    ) -> BaseFile? {
        do {
            let yaml = BaseFile.yaml(ofCodeBlock: code)
            let text = try change(try withShownViews(yaml))
            let base = try BaseFile.parse(text)
            if text != yaml {
                // Set first, so that when the block's view gets its new code from this write, this document already holds it.
                source = .codeBlock(text)
                guard codeBlockWriter?(code, text, actionName) == true else {
                    source = .codeBlock(code)
                    editError = "The code block changed in the note, so \(unsaved)."
                    return nil
                }
            }
            show(base, in: view ?? (try? BaseFile.parse(yaml))?.location(ofChangeTo: base, preferring: viewIndex)?.view)
            editError = nil
            return base
        } catch let error as BaseError {
            editError = error.message
        } catch {
            editError = "Couldn't change the base: \(error.localizedDescription)"
        }
        return nil
    }

    /// An embed shows a base without views as one table, so a change to it writes that view first.
    func withShownViews(_ text: String) throws -> String {
        isEmbedded ? try BaseFileWriter.addingDefaultView(to: text) : text
    }

    /// For a change that picks the view on screen, like adding, moving or deleting a view: Undo shows the view
    /// that was on screen before the change, and Redo shows the one the change showed. Comparing the files can't
    /// tell which view that is, since after a move every index holds another view.
    private struct ViewChoice {
        let undo: Int
        let redo: Int

        var reversed: ViewChoice { ViewChoice(undo: redo, redo: undo) }
    }

    /// Lets Undo write `snapshot` back, as long as the file still holds `written`. Undoing registers the
    /// way back, which is what Redo runs.
    private func registerUndo(_ actionName: String, restoring snapshot: NoteSnapshot, over written: NoteSnapshot, views: ViewChoice? = nil) {
        // The step holds on to the document, which can outlive its embed. See `close()`.
        undoManager?.registerUndo(withTarget: self) { [self] _ in
            restore(snapshot, over: written, actionName: actionName, views: views)
        }
        undoManager?.setActionName(actionName)
    }

    private func restore(_ snapshot: NoteSnapshot, over written: NoteSnapshot, actionName: String, views: ViewChoice?) {
        let undone = undoManager?.isRedoing == true ? "redone" : "undone"
        do {
            let restored = try NoteStore.save(snapshot, to: item.url, replacing: written)
            vault.didWriteFile()
            registerUndo(actionName, restoring: written, over: restored, views: views?.reversed)
            let base = try BaseFile.parse(restored.text)
            // A view's name going back, or forward again, takes the links to it along.
            if source == .file, let renamed = (try? BaseFile.parse(written.text))?.renamedView(in: base) {
                vault.updateLinks(toView: renamed.old, of: item, renamedTo: renamed.new, fromUndo: true)
            }
            if let view = views?.undo, base.views.indices.contains(view) {
                show(base, in: view)
                editError = nil
                return
            }
            // The change may have been made in another view, or out of sight in this one.
            let location = (try? BaseFile.parse(written.text))?.location(ofChangeTo: base, preferring: viewIndex)
            show(base, in: location?.view)
            if let location { revealed = Revealed(location: location) }
            editError = nil
        } catch NoteStoreError.changedOnDisk {
            showUndoError("The base changed on disk, so “\(actionName)” wasn't \(undone). The table now shows the base as it is.")
            // Each step of this base runs only over bytes the app wrote, and the file now holds someone else's,
            // so the steps go too. They go after this undo returns, since clearing the stack while it runs breaks it.
            Task {
                undoManager?.removeAllActions(withTarget: self)
                await load()
            }
        } catch let error as BaseError {
            showUndoError(error.message)
        } catch {
            showUndoError("Couldn't save the base: \(error.localizedDescription)")
        }
    }

    /// Under the toolbar, or in an alert once the embed that showed the document is gone. See `close()`.
    private func showUndoError(_ message: String) {
        if isClosed { vault.errorMessage = message } else { editError = message }
    }

    /// Shows the base as the app just wrote it, in `view` when given. A formula it no longer has loses its
    /// draft and its editor, so closing the editor later doesn't try to save into a formula that's gone.
    private func show(_ base: BaseFile, in view: Int?) {
        // Undo can take an embed's base back to having no views.
        let base = isEmbedded ? base.withDefaultView() : base
        for target in formulaDrafts.keys where target.key.map({ base.formulas[$0] == nil }) == true {
            formulaDrafts[target] = nil
        }
        if let key = formulaEditor?.key, base.formulas[key] == nil {
            formulaEditor = nil
        }
        let view = view.flatMap { $0 != viewIndex ? $0 : nil }
        if view != nil {
            // The editor's header may not be in the other view. Its draft waits for the editor to open again.
            formulaEditor = nil
        }
        // A renamed view keeps the rows it made, and Undo or Redo takes them along with the name.
        if let previous = self.base {
            madeRows = previous.keptPaths(madeRows, movedTo: base)
        }
        self.base = base
        query = query?.with(base)
        query?.keptPaths = madeRows
        // A new view index builds the table at once, so it comes after the base. A view that's gone, deleted
        // here or by an undo, leaves the last one on screen.
        if let view {
            viewIndex = view
        } else if !base.views.indices.contains(viewIndex), !base.views.isEmpty {
            viewIndex = base.views.count - 1
        } else {
            updateTable()
        }
    }

    func locate(_ cell: Cell) -> (BaseTable.Row, BaseTable.Column)? {
        guard let table, let row = table.rows.first(where: { $0.item.path == cell.path }),
              let column = table.columns.first(where: { $0.key == cell.key }) else { return nil }
        return (row, column)
    }

    func value(of cell: Cell) -> BaseValue? {
        guard let table, let row = table.rows.first(where: { $0.item.path == cell.path }),
              let index = table.columns.firstIndex(where: { $0.key == cell.key }) else { return nil }
        return row.cells[index]
    }
}
