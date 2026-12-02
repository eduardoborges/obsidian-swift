import Foundation
import Observation
import VaultKit

/// Where the panel puts the keyboard.
enum PropertyFocus: Hashable {
    case key(String)
    case value(String)
    /// The field that adds an item to a list or tags property.
    case newItem(String)
    /// The name of the property being added.
    case newProperty
    /// A request for whichever field the row of that key gives the keyboard to, worked out once the row shows.
    /// No view is focused with it.
    case row(String)

    /// The property the field belongs to.
    var key: String? {
        switch self {
        case .key(let key), .value(let key), .newItem(let key), .row(let key): key
        case .newProperty: nil
        }
    }
}

/// What one properties panel shows and how its edits reach the note, for the editor's header and for reading
/// view. The panel only writes a value that changed, so tabbing through the rows leaves the file alone.
@Observable
final class PropertiesPanelModel {
    var properties = NoteProperties()
    var settings: PropertySettings
    /// Changes when the note is renamed or moved.
    var notePath: String
    var resolver: LinkResolver
    /// The name typed so far for a property being added, or nil when none is. The note gets the property once
    /// the name is in.
    var newProperty: String? {
        didSet {
            if (oldValue == nil) != (newProperty == nil) { onRowsChange() }
        }
    }
    /// The key being renamed, which shows a field in place of its name.
    var renaming: String?
    /// The property whose field has the keyboard, which the Edit menu's property commands act on.
    var focusedKey: String?
    /// Set to move the keyboard. The panel takes it and clears it.
    var focusRequest: PropertyFocus?
    /// Why the last edit didn't go through, like text in a number field.
    var problem: String?

    /// Applies the edit to the note: one undo step in the editor, or a change to the note's text in reading view.
    @ObservationIgnored var write: (PropertyEdit) -> Void = { _ in }
    @ObservationIgnored var follow: (NoteLink) -> Void = { _ in }
    /// Gives the keyboard back to the note's text, as Obsidian's ⌥↓ does. Nil where there's no text to go to.
    @ObservationIgnored var leave: (() -> Void)?
    /// Runs when the row for a new property opens or closes, which can show or hide the editor's header.
    @ObservationIgnored var onRowsChange: () -> Void = {}
    /// The link and tag suggestions of the fields.
    @ObservationIgnored var suggester: PropertySuggester?

    init(settings: PropertySettings, notePath: String, resolver: LinkResolver) {
        self.settings = settings
        self.notePath = notePath
        self.resolver = resolver
    }

    /// Whether there is anything to show: properties, an empty frontmatter to add to, a property being added,
    /// or a frontmatter that can't be read.
    var isVisible: Bool {
        settings.display == .visible && (properties.hasFrontmatter || newProperty != nil)
    }

    func type(of property: FrontmatterProperty) -> PropertyType {
        settings.type(of: property)
    }

    func field(for property: FrontmatterProperty) -> PropertyField {
        PropertyField(property, type: type(of: property))
    }

    // MARK: Editing

    /// Writes `value` unless the property holds it already. A link counts as the text it's written as.
    func set(_ key: String, to value: BaseValue) {
        problem = nil
        if let current = properties[key]?.value, current == value.asWritten { return }
        write(.set(key, value))
    }

    /// Reads `text` as the property's type and writes it, or says why it can't.
    func set(_ key: String, text: String, as type: PropertyType) {
        do {
            set(key, to: try type.value(from: text))
        } catch {
            problem = error.message
        }
    }

    func remove(_ key: String) {
        problem = nil
        write(.remove(key))
    }

    /// Adds an item to a list or tags property. The items already there stay as the note writes them.
    func addItem(_ text: String, to key: String) {
        problem = nil
        write(.addItem(key, .string(text)))
    }

    func removeItem(at index: Int, from key: String) {
        problem = nil
        write(.removeItem(key, at: index))
    }

    /// With `takesFocus`, as after Return, the keyboard goes to the renamed row. Clicking elsewhere leaves it where it
    /// went.
    func rename(_ key: String, to newKey: String, takesFocus: Bool = true) {
        renaming = nil
        let name = newKey.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != key else { return }
        guard properties[name] == nil else {
            problem = "The note already has a property named “\(name)”."
            return
        }
        problem = nil
        write(.rename(key, to: name))
        if takesFocus {
            focusRequest = .row(name)
        }
    }

    func setType(_ type: PropertyType, of key: String) {
        settings.setType(type, forKey: key)
        problem = settings.error
    }

    func follow(_ link: WikiLink) {
        follow(.wiki(link))
    }

    /// Edit › Remove Property: the keyboard moves to the next row, or the one above, or back to the text.
    func removeFocusedProperty() {
        guard let key = focusedKey else { return }
        let next = neighbor(of: key, below: true) ?? neighbor(of: key, below: false)
        remove(key)
        if let next {
            focusRequest = next
        } else {
            leave?()
        }
    }

    // MARK: Adding

    /// Opens an empty row whose name field takes the keyboard, or moves to the one already open.
    func addProperty() {
        if newProperty == nil {
            newProperty = ""
        }
        focusRequest = .newProperty
    }

    /// Adds the property named so far, or drops the row when it has no name. With `takesFocus`, as after Return, the
    /// keyboard goes to the property's field, or to the one the note already has by that name.
    func commitNewProperty(takesFocus: Bool = true) {
        guard let draft = newProperty else { return }
        newProperty = nil
        let name = draft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if properties[name] == nil {
            problem = nil
            write(.add(name))
        }
        if takesFocus {
            focusRequest = .row(name)
        }
    }

    /// Esc in the name field: the row goes, and the keyboard goes back to the text.
    func cancelNewProperty() {
        newProperty = nil
        leave?()
    }

    var nameSuggestions: [String] {
        settings.suggestedNames(for: newProperty ?? "", excluding: Set(properties.properties.map(\.key)))
    }

    // MARK: Keyboard

    /// The field the row of `key` gives the keyboard to, or nil for a row with nothing to type in.
    func keyboardFocus(for key: String) -> PropertyFocus? {
        guard let property = properties[key], property.isEditable else { return nil }
        return switch field(for: property).keyboardField {
        case .value: .value(key)
        case .newItem: .newItem(key)
        case nil: nil
        }
    }

    /// The field of the nearest row above or below `key` that takes typing, for the up and down arrows.
    func neighbor(of key: String, below: Bool) -> PropertyFocus? {
        let keys = properties.properties.map(\.key)
        guard let index = keys.firstIndex(of: key) else { return nil }
        let rows = below ? Array(keys[(index + 1)...]) : keys[..<index].reversed()
        return rows.lazy.compactMap(keyboardFocus(for:)).first
    }

    /// The last row's field that takes typing, for Up on the note's first line.
    var lastKeyboardFocus: PropertyFocus? {
        properties.properties.reversed().lazy.compactMap { self.keyboardFocus(for: $0.key) }.first
    }

    func resolves(_ link: WikiLink) -> Bool {
        link.target.isEmpty || resolver.resolve(link, from: notePath) != nil
    }
}

extension PropertyEdit {
    /// The name Edit › Undo shows for the edit.
    var undoName: String {
        switch self {
        case .set, .addItem, .removeItem: "Change Property"
        case .add: "Add Property"
        case .remove: "Remove Property"
        case .rename: "Rename Property"
        }
    }
}

private extension BaseValue {
    /// The value as the panel reads it back from the YAML: a link or web address is the text it's written as.
    var asWritten: BaseValue {
        switch self {
        case .link(let link): .string(link.wikiText)
        case .url(let address, _): .string(address)
        case .list(let items): .list(items.map(\.asWritten))
        default: self
        }
    }
}
