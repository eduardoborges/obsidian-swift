import Foundation

/// Suggestions while a base cell is edited: notes after `[[` in a text or list cell, and tags in a tags cell, as
/// Obsidian's property fields suggest them.
public enum BaseCellCompletion {
    public enum Query: Equatable, Sendable {
        /// The start of a note's name, typed after `[[`.
        case note(String)
        /// The start of a tag, without its `#`.
        case tag(String)
    }

    /// What's being typed at the end of `draft` that a suggestion can finish, in a cell of type `type`. In a list
    /// only the last item counts, since commas separate the items. A comma in a link being typed doesn't.
    public static func query(in draft: String, type: PropertyType) -> Query? {
        let item = draft[itemStart(in: draft, type: type)...]
        switch type {
        case .tags:
            let name = item.hasPrefix("#") ? item.dropFirst() : item
            return name.isEmpty ? nil : .tag(String(name))
        case .text, .list:
            guard let open = item.range(of: "[[", options: .backwards), !item[open.upperBound...].contains("]]") else { return nil }
            return .note(String(item[open.upperBound...]))
        default:
            return nil
        }
    }

    /// `draft` with what `query(in:type:)` read at its end replaced by `completion`, a whole link or a tag.
    public static func completing(_ draft: String, type: PropertyType, with completion: String) -> String {
        let start = itemStart(in: draft, type: type)
        guard type != .tags else { return String(draft[..<start]) + completion }
        let open = draft[start...].range(of: "[[", options: .backwards)?.lowerBound ?? draft.endIndex
        return String(draft[..<open]) + completion
    }

    /// What picking `suggestion` writes: a link to its note, through its alias when it's one, or its tag.
    public static func completion(for suggestion: LinkSuggestion, resolver: LinkResolver) -> String {
        switch suggestion.kind {
        case .alias(let alias, let file): "[[\(resolver.linkTarget(for: file))|\(alias)]]"
        case .file(let file), .heading(_, let file), .block(_, let file): "[[\(resolver.linkTarget(for: file))]]"
        case .tag(let tag, _): tag
        }
    }

    /// Where the item being typed starts: after the last comma that separates items and the blanks after it in a
    /// list, or else at the start of the text.
    private static func itemStart(in draft: String, type: PropertyType) -> String.Index {
        guard type == .list || type == .tags, let comma = PropertyType.itemSeparators(in: draft[...]).last else { return draft.startIndex }
        let afterComma = draft.index(after: comma)
        return draft[afterComma...].firstIndex { !$0.isWhitespace } ?? draft.endIndex
    }
}

extension PropertyType {
    /// The text a date picker puts in a cell for `date`: the day alone for a date property, and the day and
    /// time for a date and time.
    public func editingText(for date: Date) -> String {
        self == .dateTime ? BaseValue.date(date).editingText : BaseValue.date(BaseDates.calendar.startOfDay(for: date)).editingText
    }

    /// The date a cell's text stands for, for its date picker, or `nil` when the text isn't a date.
    public func date(fromEditingText text: String) -> Date? {
        guard case .date(let date)? = try? value(from: text) else { return nil }
        return date
    }
}
