import Foundation

/// The variables of the Templates core plugin, filled in when a template is inserted or a daily note is made
/// from one: `{{title}}`, `{{date}}`, `{{time}}`, and `{{date:FORMAT}}` or `{{time:FORMAT}}` with a Moment.js
/// format. Names ignore case and spaces inside the braces, as in Obsidian.
public struct TemplateVariables: Sendable {
    /// The note's name, without `.md`.
    public var title: String
    public var date: Date
    /// For a bare `{{date}}`.
    public var dateFormat: String
    /// For a bare `{{time}}`.
    public var timeFormat: String
    public var timeZone: TimeZone
    public var locale: Locale

    public init(
        title: String, date: Date, dateFormat: String = "YYYY-MM-DD", timeFormat: String = "HH:mm",
        timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) {
        self.title = title
        self.date = date
        self.dateFormat = dateFormat
        self.timeFormat = timeFormat
        self.timeZone = timeZone
        self.locale = locale
    }

    /// With the formats from the Templates settings.
    public init(
        title: String, date: Date, settings: TemplateSettings,
        timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) {
        self.init(
            title: title, date: date, dateFormat: settings.dateFormat, timeFormat: settings.timeFormat,
            timeZone: timeZone, locale: locale
        )
    }

    public func expand(_ template: String) -> String {
        template.replacing(Self.pattern) { match in
            let format = match.output.format.map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }
            switch match.output.name.lowercased() {
            case "title":
                // `{{title:…}}` isn't a variable, so it stays as written.
                return format == nil ? title : String(match.output.0)
            case "date":
                return formatted(format.flatMap { $0.isEmpty ? nil : $0 } ?? dateFormat)
            default:
                return formatted(format.flatMap { $0.isEmpty ? nil : $0 } ?? timeFormat)
            }
        }
    }

    /// `date` in a Moment.js format, in local time.
    public func formatted(_ format: String) -> String {
        MomentFormat.string(from: date, format: format, timeZone: timeZone, locale: locale)
    }

    nonisolated(unsafe) private static let pattern = /\{\{\s*(?<name>title|date|time)\s*(?<format>:[^}]*)?\}\}/
        .ignoresCase()
}

/// The template notes the Templates plugin offers, and what inserting one does to a note.
public enum Templates {
    /// The notes in `folder` and the folders inside it, by path. Empty when `folder` is empty or isn't a folder
    /// in the vault.
    public static func list(in tree: [VaultItem], folder: String) -> [VaultItem] {
        guard !folder.isEmpty, let item = tree.item(atPath: folder), item.kind == .folder else { return [] }
        return (item.children ?? []).allFiles
            .filter { $0.kind == .note }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The note a template setting names: a vault path with or without `.md`, or a name a link would find.
    public static func file(named setting: String, resolver: LinkResolver) -> VaultItem? {
        let setting = setting.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !setting.isEmpty else { return nil }
        let file = resolver.file(atPath: setting) ?? resolver.file(atPath: setting + ".md") ?? resolver.resolve(WikiLink(target: setting))
        return file?.kind == .note ? file : nil
    }

    /// What inserting `template`, with its variables filled in already, does to `note`: the note's text with the
    /// template's properties merged into its own, and the rest of the template, which goes in at the caret.
    public static func insertion(of template: String, into note: String) -> (note: String, body: String) {
        (PropertyMerge.merging(template, into: note), String(Frontmatter.body(of: template)))
    }

    /// Where the template's body goes once its properties are in `merged`: the selection the user had in `note`,
    /// moved with the text, in UTF-16 units. A selection in or before the properties moves to just after them, so
    /// the body never lands above a block the merge put at the top, or inside the YAML.
    public static func bodySelection(_ selection: NSRange, in note: String, merged: String) -> NSRange {
        let oldBodyStart = bodyStart(of: note)
        let newBodyStart = bodyStart(of: merged)
        guard selection.location >= oldBodyStart else {
            return NSRange(location: newBodyStart, length: 0)
        }
        let shift = (merged as NSString).length - (note as NSString).length
        return NSRange(location: max(selection.location + shift, newBodyStart), length: selection.length)
    }

    /// Where the text after the frontmatter starts, in UTF-16 units.
    private static func bodyStart(of text: String) -> Int {
        guard let frontmatter = Frontmatter.find(in: text) else { return 0 }
        return text.utf16.distance(from: text.startIndex, to: frontmatter.blockRange.upperBound)
    }
}
