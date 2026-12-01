import Foundation
import VaultKit

/// A formula that shows one property with functions applied, like `"R$ " + valor.toFixed(2)`, can't be edited
/// itself, but a double-click on its cell edits that property: the field starts with the note's own value, and
/// saving writes it into the note. See `BaseFile.sourceProperty(ofFormula:)`.
extension BaseDocument {
    /// The property a double-click on the cell edits, when the app can write it back exactly. A checkbox has no
    /// text to edit, so it's left out.
    func sourceProperty(of row: BaseTable.Row, column: BaseTable.Column) -> String? {
        guard let formula = column.formulaKey, let key = formulaSources[formula], canWrite(row, property: key),
              propertyType(of: key) != .checkbox,
              query?.property(key, ofFile: row.item.path).survivesEditing(forKey: key) == true else { return nil }
        return key
    }

    /// Opens the field of a formula's cell on the property it's worked out from. Says whether it did.
    @discardableResult
    func editSource(of cell: Cell) -> Bool {
        guard let (row, column) = locate(cell), sourceProperty(of: row, column: column) != nil else { return false }
        startEditing(cell)
        return true
    }

    /// The property the cell's field writes: the cell's own, or the one its formula reads.
    func editedProperty(of cell: Cell) -> String? {
        guard cell.key.hasPrefix("formula.") else { return cell.key }
        return formulaSources[String(cell.key.dropFirst("formula.".count))]
    }

    /// The value the cell's field starts from.
    func editedValue(of cell: Cell) -> BaseValue? {
        guard let key = editedProperty(of: cell) else { return nil }
        return key == cell.key ? value(of: cell) : query?.property(key, ofFile: cell.path)
    }

    /// The type the field's text is read as.
    func editingType(of cell: Cell) -> PropertyType? {
        guard let key = editedProperty(of: cell) else { return nil }
        return key == cell.key ? columnTypes[key] : propertyType(of: key)
    }
}
