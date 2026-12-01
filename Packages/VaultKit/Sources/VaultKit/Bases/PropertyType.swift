import Foundation

/// What kind of value a property holds, which decides how text typed in a table cell is read.
/// These are the types Obsidian offers for a property.
public enum PropertyType: String, Sendable {
    case text, list, tags, number, checkbox, date, dateTime

    /// The types a vault sets in `.obsidian/types.json`, where Obsidian saves the type picked for each property.
    public static func declared(inVault root: URL) -> [String: PropertyType] {
        guard let data = try? Data(contentsOf: root.appending(path: ".obsidian/types.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let types = json["types"] as? [String: String] else { return [:] }
        return types.compactMapValues(PropertyType.init(obsidianName:))
    }

    init?(obsidianName: String) {
        switch obsidianName {
        case "text": self = .text
        case "multitext", "aliases": self = .list
        case "tags": self = .tags
        case "number": self = .number
        case "checkbox": self = .checkbox
        case "date": self = .date
        case "datetime": self = .dateTime
        default: return nil
        }
    }

    /// For a property the vault doesn't declare: the type most of its current values have.
    public static func inferred(forKey key: String, from values: [BaseValue]) -> PropertyType {
        if key == "tags" { return .tags }
        var counts: [PropertyType: Int] = [:]
        for value in values {
            let type: PropertyType? = switch value {
            case .bool: .checkbox
            case .number: .number
            case .date(let date): BaseDates.isMidnight(date) ? .date : .dateTime
            case .list: .list
            case .link, .url: .text
            case .string(let string): string.isEmpty ? nil : .text
            default: nil
            }
            if let type { counts[type, default: 0] += 1 }
        }
        // A tie goes to the type listed first, so the result never depends on dictionary order.
        var best = PropertyType.text
        var bestCount = 0
        for type in [PropertyType.text, .list, .number, .checkbox, .date, .dateTime] where counts[type, default: 0] > bestCount {
            best = type
            bestCount = counts[type, default: 0]
        }
        return best
    }

    /// Reads what was typed in a cell. Empty text clears the property.
    public func value(from input: String) throws(BaseError) -> BaseValue {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .null }

        switch self {
        case .text:
            return Self.textOrLink(text)
        case .list, .tags:
            return .list(Self.listItems(in: text).compactMap { item(from: String($0)) })
        case .number:
            // A comma works as the decimal separator too, as in "4,5".
            let normalized = text.contains(".") ? text : text.replacingOccurrences(of: ",", with: ".")
            guard let number = Double(normalized), number.isFinite else { throw .evaluation("“\(text)” isn't a number.") }
            return .number(number)
        case .checkbox:
            switch text.lowercased() {
            case "true", "yes", "1", "x": return .bool(true)
            case "false", "no", "0": return .bool(false)
            default: throw .evaluation("“\(text)” isn't true or false.")
            }
        case .date, .dateTime:
            guard let date = BaseDates.parse(text, rollingOver: false) else {
                throw .evaluation("“\(text)” isn't a date. Type it as YYYY-MM-DD.")
            }
            return .date(date)
        }
    }

    /// A list typed as text, cut into its items. Commas separate them, except inside a `[[link]]`, whose note or
    /// alias can have one, as in `[[Smith, John]]`.
    static func listItems(in text: String) -> [Substring] {
        var items: [Substring] = []
        var start = text.startIndex
        for comma in itemSeparators(in: text[...]) {
            items.append(text[start..<comma])
            start = text.index(after: comma)
        }
        return items + [text[start...]]
    }

    /// The commas that separate a list's items: those outside `[[` and `]]`. A link that isn't closed yet runs to
    /// the end of the text, as one being typed does.
    static func itemSeparators(in text: Substring) -> [String.Index] {
        var separators: [String.Index] = []
        var isInLink = false
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            if rest.hasPrefix(isInLink ? "]]" : "[[") {
                isInLink.toggle()
                index = text.index(index, offsetBy: 2)
                continue
            }
            if !isInLink, text[index] == "," { separators.append(index) }
            index = text.index(after: index)
        }
        return separators
    }

    /// One item of a list or tags property, read whole, commas and all: a tag without its `#`, or text or a link.
    /// `nil` for blank text.
    func item(from input: String) -> BaseValue? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return self == .tags ? .string(text.hasPrefix("#") ? String(text.dropFirst()) : text) : Self.textOrLink(text)
    }

    /// The value as a property of this type holds it. Obsidian goes by the declared type, so text that spells
    /// a date, a number, or true or false counts as one even when the YAML quotes it. Anything else stays as
    /// it is.
    func reading(_ value: BaseValue) -> BaseValue {
        guard case .string(let text) = value else { return value }
        switch self {
        case .date, .dateTime:
            return BaseDates.parse(text).map(BaseValue.date) ?? value
        case .number:
            // Blank text stays blank rather than turning into 0, as JavaScript's `Number()` would.
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let number = BaseValue.javaScriptNumber(text), number.isFinite else { return value }
            return .number(number)
        case .checkbox:
            switch text.lowercased() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            default: return value
            }
        case .text, .list, .tags:
            return value
        }
    }

    private static func textOrLink(_ text: String) -> BaseValue {
        BaseValue(yaml: text)
    }
}

extension BaseValue {
    /// A cell's text while it's being edited. `PropertyType.value(from:)` reads it back to the same value,
    /// unless `survivesEditing` says otherwise.
    public var editingText: String {
        switch self {
        case .null: ""
        case .number(let number): YAMLText.number(number)
        case .date(let date):
            if BaseDates.isMidnight(date) {
                BaseDates.format(date, "YYYY-MM-DD")
            } else {
                BaseDates.format(date, BaseDates.calendar.component(.second, from: date) == 0 ? "YYYY-MM-DD HH:mm" : "YYYY-MM-DD HH:mm:ss")
            }
        case .link(let link): link.wikiText
        case .list(let items): items.map(\.editingText).joined(separator: ", ")
        default: text
        }
    }

    /// Whether the cell's text reads back to this same value, so an edit can't change the parts you
    /// didn't touch. A list item with a comma in it fails, since commas separate the items (a link's comma
    /// doesn't), and so do objects, which have no single text.
    public func survivesEditing(forKey key: String) -> Bool {
        (try? PropertyType.inferred(forKey: key, from: [self]).value(from: editingText)) == self
    }

    /// Whether writing the value Yams read as `raw` gives the same YAML value back. A link is written as
    /// `[[target#heading|alias]]`, so one written another way, like with blanks inside the brackets, isn't,
    /// and values Yams reads as other types become text.
    static func writesBackExactly(_ raw: Any?) -> Bool {
        switch raw {
        case nil, is NSNull, is Bool, is Int, is Double, is Date:
            return true
        case let string as String:
            if case .link(let link) = BaseValue(yaml: string) {
                return string == link.wikiText
            }
            return true
        case let list as [Any]:
            return list.allSatisfy(writesBackExactly)
        default:
            return false
        }
    }
}
