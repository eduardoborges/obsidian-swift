import Foundation

/// What the properties panel shows for a property, given the type it has: a value for the field that type uses.
public enum PropertyField: Equatable, Sendable {
    /// A text field. A value that is one whole `[[link]]` or web address shows as a link (see `link(in:)`).
    case text(String)
    /// Removable pills and a field to add one. Each item as the YAML holds it, so the ones not touched write
    /// back unchanged.
    case list([BaseValue])
    /// Like a list, with each tag shown as `#tag`.
    case tags([String])
    case number(Double?)
    case checkbox(Bool)
    case date(Date?)
    case dateTime(Date?)
    /// A nested map, or a list inside a list, which only the Markdown source can edit.
    case nested(String)
    /// A value the type can't hold, like text in a number property: shown as text, and an edit writes the type.
    case mismatch(String)

    public init(_ property: FrontmatterProperty, type: PropertyType) {
        let value = property.value
        guard property.isEditable else {
            self = .nested(value.text)
            return
        }
        switch (type, type.reading(value)) {
        case (_, .null):
            self = Self.empty(type)
        case (.text, .list):
            self = .mismatch(value.editingText)
        case (.text, let value):
            self = .text(value.editingText)
        case (.list, .list(let items)):
            self = .list(items)
        case (.list, let value):
            self = .list([value])
        case (.tags, .list(let items)):
            self = .tags(items.map(\.text))
        case (.tags, let value):
            self = .tags([value.text])
        case (.number, .number(let number)):
            self = .number(number)
        case (.checkbox, .bool(let bool)):
            self = .checkbox(bool)
        case (.date, .date(let date)):
            self = .date(date)
        case (.dateTime, .date(let date)):
            self = .dateTime(date)
        case (_, let value):
            self = .mismatch(value.editingText)
        }
    }

    private static func empty(_ type: PropertyType) -> PropertyField {
        switch type {
        case .text: .text("")
        case .list: .list([])
        case .tags: .tags([])
        case .number: .number(nil)
        case .checkbox: .checkbox(false)
        case .date: .date(nil)
        case .dateTime: .dateTime(nil)
        }
    }

    /// Where the panel's keyboard goes in a row: the field its value is typed in, or the field that adds an item
    /// to a list. Nil for a checkbox, a date and a nested value, which the arrow keys pass over. A date picker
    /// would take the arrows to change the date.
    public enum KeyboardField: Equatable, Sendable {
        case value
        case newItem
    }

    public var keyboardField: KeyboardField? {
        switch self {
        case .text, .number, .mismatch: .value
        case .list, .tags: .newItem
        case .checkbox, .date, .dateTime, .nested: nil
        }
    }

    /// The link a text value is, when the whole value is one `[[link]]`, as Obsidian reads a link in a property.
    public static func link(in text: String) -> WikiLink? {
        if case .link(let link) = BaseValue(yaml: text) { link.wikiLink } else { nil }
    }

    /// The address a text value is, when the whole value is one, like `https://obsidian.md`.
    public static func webAddress(in text: String) -> URL? {
        BaseValue.isWebAddress(text) ? URL(string: text) : nil
    }

    /// What a link in a property shows: its alias, or the note and heading the way reading view writes them, as in
    /// `Note › Heading`.
    public static func title(of link: WikiLink) -> String {
        if let alias = link.alias, !alias.isEmpty { return alias }
        guard let heading = link.heading, !heading.isEmpty else { return link.target }
        let path = heading.split(separator: "#").joined(separator: " › ")
        return link.target.isEmpty ? path : "\(link.target) › \(path)"
    }

    /// The text the value shows, one per item of a list, for reading view's find bar. A number, a date or a checkbox
    /// is a control with no text in it, as in Obsidian, whose find bar skips them too.
    public var shownTexts: [String] {
        func shown(_ text: String) -> String {
            Self.link(in: text).map(Self.title(of:)) ?? text
        }
        return switch self {
        case .text(let text): [shown(text)]
        case .mismatch(let text): [text]
        case .list(let items): items.map { shown($0.editingText) }
        case .tags(let tags): tags.map { $0.hasPrefix("#") ? $0 : "#" + $0 }
        case .number, .checkbox, .date, .dateTime, .nested: []
        }
    }
}

extension PropertyType {
    /// What a date or date and time picked in the panel writes: `2026-11-30` for a date, and
    /// `2026-11-30T14:30:00` for a date and time, the form Obsidian's help gives. A date and time at midnight keeps
    /// its time, which a date value would drop.
    public func value(for date: Date) -> BaseValue {
        switch self {
        case .dateTime:
            .string(BaseDates.format(date, "YYYY-MM-DDTHH:mm:ss"))
        default:
            .date(BaseDates.calendar.startOfDay(for: date))
        }
    }

    /// The name `.obsidian/types.json` uses for the type.
    public var obsidianName: String {
        switch self {
        case .text: "text"
        case .list: "multitext"
        case .tags: "tags"
        case .number: "number"
        case .checkbox: "checkbox"
        case .date: "date"
        case .dateTime: "datetime"
        }
    }

    /// As Obsidian's type menu names it.
    public var title: String {
        switch self {
        case .text: "Text"
        case .list: "List"
        case .tags: "Tags"
        case .number: "Number"
        case .checkbox: "Checkbox"
        case .date: "Date"
        case .dateTime: "Date & time"
        }
    }

    /// The types the panel's menu offers. Obsidian keeps Tags for the `tags` property alone.
    public static let choices: [PropertyType] = [.text, .list, .number, .checkbox, .date, .dateTime]

    /// The properties whose type Obsidian fixes: `tags`, `aliases` and `cssclasses`.
    public static func fixed(forKey key: String) -> PropertyType? {
        switch key {
        case "tags": .tags
        case "aliases", "cssclasses": .list
        default: nil
        }
    }

    /// The type a property shows with: the one Obsidian fixes for it or the vault declares, else the one its values
    /// across the vault have, else the type of `value`.
    public static func resolved(
        forKey key: String, declared: [String: PropertyType], catalog: PropertyCatalog = PropertyCatalog(), value: BaseValue = .null
    ) -> PropertyType {
        fixed(forKey: key) ?? declared[key] ?? catalog.inferredTypes[key] ?? inferred(forKey: key, from: [value.readingDateText()])
    }
}
