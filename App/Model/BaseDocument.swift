import Foundation
import Observation
import VaultKit

/// An open base: the table for the selected view, and the cell being edited. An edit goes straight into
/// the note's frontmatter, where Obsidian keeps properties, so Obsidian sees the same change.
@Observable
final class BaseDocument {
    struct Cell: Hashable {
        let path: String
        let key: String
    }

    let item: VaultItem
    private(set) var base: BaseFile?
    private(set) var table: BaseTable?
    private(set) var loadError: String?
    var viewIndex = 0 {
        didSet { if viewIndex != oldValue { updateTable() } }
    }

    /// The cell being edited and its text. They live here rather than in the cell, so a reload of the
    /// table while you type doesn't throw the text away.
    private(set) var editing: Cell?
    var draft = ""
    /// Why the last edit didn't reach the note. Shown above the table until the next edit.
    private(set) var editError: String?
    /// Worked out once per table, since every cell in a column asks for it.
    private(set) var columnTypes: [String: PropertyType] = [:]

    private unowned let vault: VaultModel
    private var query: BaseQuery?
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

    init(item: VaultItem, vault: VaultModel) {
        self.item = item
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
        let base: BaseFile
        do {
            base = try BaseFile.parse(try String(contentsOf: item.url, encoding: .utf8))
        } catch let error as BaseError {
            loadError = error.message
            return
        } catch {
            loadError = error.localizedDescription
            return
        }

        declaredTypes = vault.root.map(PropertyType.declared(inVault:)) ?? [:]
        self.base = base
        let query = BaseQuery(base: base, basePath: item.path, records: records, resolver: vault.resolver)
        for write in writesDuringLoads where write.serial > startSerial {
            query.replace(BaseRecord.load(write.item))
        }
        self.query = query
        viewIndex = min(viewIndex, max(base.views.count - 1, 0))
        loadError = nil
        updateTable()
    }

    private func updateTable() {
        guard let base, let query, base.views.indices.contains(viewIndex) else {
            table = nil
            return
        }
        let table = query.table(for: base.views[viewIndex])
        columnTypes = Dictionary(uniqueKeysWithValues: table.columns.enumerated().map { index, column in
            (column.key, declaredTypes[column.key] ?? .inferred(forKey: column.key, from: table.rows.map { $0.cells[index] }))
        })
        self.table = table
    }

    // MARK: Editing

    /// Note properties can be edited when the app can write them back exactly. Formulas and file info
    /// are worked out by the base.
    func isEditable(_ value: BaseValue, column: BaseTable.Column, row: BaseTable.Row) -> Bool {
        column.isProperty && row.item.kind == .note && !row.readOnlyKeys.contains(column.key)
            && value.survivesEditing(forKey: column.key)
    }

    func isEditable(_ cell: Cell) -> Bool {
        guard let (row, column) = locate(cell), let value = value(of: cell) else { return false }
        return isEditable(value, column: column, row: row)
    }

    func beginEditing(_ cell: Cell) {
        guard isEditable(cell), editing != cell else { return }
        // Moving to another cell saves the one before. Text that doesn't fit its column is dropped, and
        // the error says why.
        if editing != nil, !commitEdit() {
            editing = nil
        }
        editing = cell
        draft = value(of: cell)?.editingText ?? ""
    }

    /// Saves the typed text. When it doesn't fit the column's type, the cell stays open and the error says
    /// why, so nothing is written as the wrong type.
    @discardableResult
    func commitEdit() -> Bool {
        guard let cell = editing else { return true }
        guard draft != value(of: cell)?.editingText ?? "" else {
            editing = nil
            return true
        }
        do {
            let value = try (columnTypes[cell.key] ?? .text).value(from: draft)
            editing = nil
            write(value, to: cell)
            return true
        } catch {
            editError = error.message
            return false
        }
    }

    func cancelEdit() {
        editing = nil
        editError = nil
    }

    /// Checkboxes change on click, with no text field.
    func toggle(_ cell: Cell) {
        guard isEditable(cell) else { return }
        write(.bool(value(of: cell) != .bool(true)), to: cell)
    }

    private func write(_ value: BaseValue, to cell: Cell) {
        guard let (row, _) = locate(cell) else { return }
        let note = row.item
        do {
            // Reads the note again instead of trusting the table, so a change made in Obsidian since the
            // table loaded survives, and the save is refused if the file changes in between.
            let snapshot = try NoteStore.load(note.url)
            let text = PropertyWriter.setting(cell.key, to: value, in: snapshot.text)
            if text != snapshot.text {
                _ = try NoteStore.save(text, to: note.url, replacing: snapshot)
                vault.didWriteFile()
                writeSerial += 1
                if runningLoads > 0 {
                    writesDuringLoads.append((writeSerial, note))
                }
            }
            editError = nil
        } catch NoteStoreError.changedOnDisk {
            editError = "“\(note.name)” changed on disk while saving, so the edit wasn't saved. The table now shows the note as it is."
        } catch NoteStoreError.notUTF8 {
            editError = "“\(note.name)” isn't UTF-8 text, so it can't be edited."
        } catch {
            editError = "Couldn't save “\(note.name)”: \(error.localizedDescription)"
        }
        query?.replace(BaseRecord.load(note))
        updateTable()
    }

    // MARK: Summaries

    /// The summaries that fit a column's type, then the ones the base defines itself.
    func summaryChoices(for column: BaseTable.Column) -> [String] {
        let typed: [String] = switch columnTypes[column.key] {
        case .number: ["Sum", "Average", "Median", "Min", "Max", "Range", "Stddev"]
        case .date, .dateTime: ["Earliest", "Latest", "Range"]
        case .checkbox: ["Checked", "Unchecked"]
        default: []
        }
        return typed + ["Empty", "Filled", "Unique"] + (base?.summaries.keys.sorted() ?? [])
    }

    /// Picks the summary under a column, or removes it with `nil`. The choice is saved in the `.base`
    /// file, where Obsidian keeps it too.
    func setSummary(_ name: String?, forColumn key: String) {
        guard let query else { return }
        do {
            let snapshot = try NoteStore.load(item.url)
            let text = try BaseFileWriter.settingSummary(name, forColumn: key, inView: viewIndex, of: snapshot.text)
            if text != snapshot.text {
                _ = try NoteStore.save(text, to: item.url, replacing: snapshot)
                vault.didWriteFile()
            }
            let base = try BaseFile.parse(text)
            self.base = base
            self.query = query.with(base)
            editError = nil
            updateTable()
        } catch NoteStoreError.changedOnDisk {
            editError = "The base changed on disk while saving, so the summary wasn't saved."
        } catch let error as BaseError {
            editError = error.message
        } catch {
            editError = "Couldn't save the base: \(error.localizedDescription)"
        }
    }

    private func locate(_ cell: Cell) -> (BaseTable.Row, BaseTable.Column)? {
        guard let table, let row = table.rows.first(where: { $0.item.path == cell.path }),
              let column = table.columns.first(where: { $0.key == cell.key }) else { return nil }
        return (row, column)
    }

    private func value(of cell: Cell) -> BaseValue? {
        guard let table, let row = table.rows.first(where: { $0.item.path == cell.path }),
              let index = table.columns.firstIndex(where: { $0.key == cell.key }) else { return nil }
        return row.cells[index]
    }
}
