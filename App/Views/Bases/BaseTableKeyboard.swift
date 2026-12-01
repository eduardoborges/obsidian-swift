import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VaultKit

/// Where the keyboard is in a base's table: on the table itself, which moves through the cells, or in the field
/// of the cell being edited.
enum BaseTableFocus: Hashable {
    case table
    case cell(BaseDocument.Cell)

    /// The key Shift-Tab sends.
    static let backtab = KeyEquivalent("\u{19}")
}

extension FocusState<BaseTableFocus?>.Binding {
    /// Gives the keyboard back to the table, as when a cell's field closes. SwiftUI ignores `.table` while focus
    /// still names a cell, even once that cell's field is gone, so focus clears first and moves on the next turn.
    @MainActor func returnToTable() {
        guard case .cell = wrappedValue else {
            wrappedValue = .table
            return
        }
        wrappedValue = nil
        Task { wrappedValue = .table }
    }
}

extension View {
    /// Lets the keyboard move through the table's cells, as in Obsidian: the arrows, Tab and Shift-Tab, Home and
    /// End, Page Up and Page Down, with Shift to select as it goes, Command-A for the group, Return to edit and
    /// Escape to select one cell again. The table takes the keyboard when it appears while `vault.pendingFocus`
    /// names the base, as after the quick switcher opens it.
    func baseTableKeyboard(document: BaseDocument, vault: VaultModel, focus: FocusState<BaseTableFocus?>.Binding) -> some View {
        modifier(BaseTableKeyboard(document: document, vault: vault, focus: focus))
    }
}

private struct BaseTableKeyboard: ViewModifier {
    let document: BaseDocument
    let vault: VaultModel
    var focus: FocusState<BaseTableFocus?>.Binding
    @State private var height: CGFloat = 0

    /// About the height of a row, to work out how many Page Down moves.
    private static let rowHeight: CGFloat = 31

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused(focus, equals: .table)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .onKeyPress(keys: [
                .upArrow, .downArrow, .leftArrow, .rightArrow, .pageUp, .pageDown, .home, .end, .tab,
                .return, .escape, .space, BaseTableFocus.backtab,
            ]) { press in
                if let cell = document.editing { return closeDateCell(cell, on: press) }
                // Any other text field keeps its keys.
                if (NSApp.keyWindow?.firstResponder as? NSTextView)?.isFieldEditor == true { return .ignored }
                guard let key = Self.tableKey(for: press, pageRows: pageRows) else { return .ignored }
                return document.perform(key) ? .handled : .ignored
            }
            // Edit › Select All (⌘A) selects the active cell's group, as in Obsidian.
            .onCommand(#selector(NSResponder.selectAll(_:)), perform: takesCellCommands ? { document.perform(.selectGroup) } : nil)
            // Edit › Copy (⌘C) puts the selected cells on the clipboard, Paste (⌘V) writes into them, and Delete,
            // Backspace or Edit › Delete clears them.
            .onCopyCommand(perform: takesCellCommands ? { document.copySelectedCells().map(Self.items) ?? [] } : nil)
            .onPasteCommand(of: [.plainText]) { _ in
                takesCellCommands ? NSPasteboard.general.string(forType: .string) : nil
            } perform: { text in
                document.paste(text)
            }
            .onDeleteCommand(perform: takesCellCommands ? { document.clearSelectedCells() } : nil)
            .onChange(of: document.tableFocusRequest) { focus.returnToTable() }
            // The table keeps the keyboard as a whole, so VoiceOver hears where the selection went.
            .onChange(of: document.selection) {
                guard focus.wrappedValue == .table, let text = document.selectionAnnouncement else { return }
                AccessibilityNotification.Announcement(text).post()
            }
            .onAppear(perform: takePendingFocus)
            .onChange(of: vault.pendingFocus, takePendingFocus)
    }

    /// Whether Select All, Copy, Paste and Delete work on the selected cells. While a cell is edited they belong
    /// to the cell, so a date picker's Delete doesn't clear the selection under it.
    private var takesCellCommands: Bool {
        document.hasSelection && document.editing == nil
    }

    /// Return saves a date cell and Escape lets it go, in case its picker never took the keyboard from the
    /// table. Every other key, and every key while a text cell is edited, belongs to the cell.
    private func closeDateCell(_ cell: BaseDocument.Cell, on press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty, [.date, .dateTime].contains(document.editingType(of: cell)) else {
            return .ignored
        }
        switch press.key {
        case .return:
            if document.commitEdit() { focus.returnToTable() }
        case .escape:
            document.cancelEdit()
            focus.returnToTable()
        default:
            return .ignored
        }
        return .handled
    }

    /// Plain text for anything that pastes text, tab-separated values for spreadsheets, and Markdown.
    private static func items(for copied: BaseCellCopy) -> [NSItemProvider] {
        let provider = NSItemProvider(object: copied.tabSeparated as NSString)
        for (type, text) in [(UTType.utf8TabSeparatedText, copied.tabSeparated), (Self.markdown, copied.markdown)] {
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
                completion(Data(text.utf8), nil)
                return nil
            }
        }
        return [provider]
    }

    private static let markdown = UTType(importedAs: "net.daringfireball.markdown")

    /// The rows a page holds, less one, so a page keeps a row of the one before in sight.
    private var pageRows: Int {
        max(Int(height / Self.rowHeight) - 2, 1)
    }

    /// What `press` does to the table, or `nil` for a key the table leaves alone, like Option with an arrow.
    static func tableKey(for press: KeyPress, pageRows: Int) -> BaseDocument.TableKey? {
        let modifiers = press.modifiers.subtracting([.function, .numericPad, .capsLock])
        let shift = modifiers.contains(.shift)
        let command = modifiers.contains(.command)
        guard modifiers.isSubset(of: [.shift, .command]) || press.key == .space else { return nil }
        switch press.key {
        case .upArrow: return .move(command ? .firstRow : .up, extending: shift)
        case .downArrow: return .move(command ? .lastRow : .down, extending: shift)
        case .leftArrow: return .move(command ? .firstColumn : .left, extending: shift)
        case .rightArrow: return .move(command ? .lastColumn : .right, extending: shift)
        case .home where !command: return .move(.firstColumn, extending: shift)
        case .end where !command: return .move(.lastColumn, extending: shift)
        case .pageUp where !command: return .move(.pageUp(pageRows), extending: shift)
        case .pageDown where !command: return .move(.pageDown(pageRows), extending: shift)
        case .tab where !command, BaseTableFocus.backtab where !command:
            return .move(press.key == .tab && !shift ? .next : .previous, extending: false)
        case .return where modifiers.isEmpty: return .activate
        case .escape where modifiers.isEmpty: return .collapse
        case .space where modifiers == [.control]: return .selectColumns
        case .space where modifiers == [.shift]: return .selectRows
        default: return nil
        }
    }

    private func takePendingFocus() {
        guard vault.pendingFocus == document.item.path else { return }
        vault.pendingFocus = nil
        // A view that appears in the same update that closes the quick switcher loses the keyboard to it, so
        // the focus is requested again until it sticks.
        Task {
            for _ in 0..<10 where focus.wrappedValue != .table {
                focus.wrappedValue = .table
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

extension View {
    /// A cell of the table that shows whether it's selected. A click makes it the active cell, a Shift-click
    /// selects as far as it, and a click on a cell that can be edited starts editing it. A double-click on a formula's
    /// cell edits the property the formula shows, when it shows only one.
    func selectableCell(at position: BaseCellSelection.Position, cell: BaseDocument.Cell, document: BaseDocument,
                        focus: FocusState<BaseTableFocus?>.Binding) -> some View {
        modifier(SelectableCell(position: position, cell: cell, document: document, focus: focus))
    }
}

private struct SelectableCell: ViewModifier {
    let position: BaseCellSelection.Position
    let cell: BaseDocument.Cell
    let document: BaseDocument
    var focus: FocusState<BaseTableFocus?>.Binding

    func body(content: Content) -> some View {
        let selection = document.isEmbedded ? nil : document.selection
        // A block of cells gets a tint. The active cell gets a border, in the accent color while the table has
        // the keyboard.
        let isInBlock = selection.map { !$0.isSingleCell && $0.contains(position) } ?? false
        let isActive = selection?.active == position
        content
            // As tall as the row, which a taller cell beside it can stretch. An embed shows no selection and takes
            // its height from its rows, so its cells keep their own.
            .frame(maxHeight: document.isEmbedded ? nil : .infinity)
            .background(isInBlock ? Color.accentColor.opacity(0.14) : .clear)
            .overlay {
                if isActive {
                    Rectangle()
                        .strokeBorder(focus.wrappedValue == .table ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                // The second click of a double-click can arrive after the double-click has opened the cell's field.
                if !document.click(cell, at: position, extending: NSEvent.modifierFlags.contains(.shift)), !document.isEmbedded,
                   document.editing != cell {
                    focus.returnToTable()
                }
            }
            // Alongside the single click, so selecting a cell doesn't wait to see if a second click follows.
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { document.editSource(of: cell) },
                including: cell.key.hasPrefix("formula.") ? .all : .subviews
            )
            .accessibilityAddTraits(isInBlock || isActive ? .isSelected : [])
    }
}
