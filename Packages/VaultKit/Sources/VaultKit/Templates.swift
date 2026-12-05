import Foundation

/// The variables of the Templates core plugin, filled in when a template is inserted or a daily note is made
/// from one: `{{title}}`, `{{date}}`, `{{time}}`, and `{{date:FORMAT}}` or `{{time:FORMAT}}` with a Moment.js
/// format. They're read as Obsidian 1.15.1 reads them: names ignore case, but `{{ title }}`, with spaces, stays as
/// written, and so does a format's leading space.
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
        template
            .replacing(Self.titlePattern) { _ in title }
            .replacing(Self.dateTimePattern) { match in
                let format = match.output.format.map(String.init).flatMap { $0.isEmpty ? nil : $0 }
                let isDate = match.output.name.lowercased() == "date"
                return formatted(format ?? (isDate ? dateFormat : timeFormat))
            }
    }

    /// `date` in a Moment.js format, in local time.
    public func formatted(_ format: String) -> String {
        MomentFormat.string(from: date, format: format, timeZone: timeZone, locale: locale)
    }

    nonisolated(unsafe) private static let titlePattern = /\{\{title\}\}/.ignoresCase()
    nonisolated(unsafe) private static let dateTimePattern = /\{\{(?<name>date|time)(?::(?<format>.*?))?\}\}/.ignoresCase()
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

    /// The note a template setting names: a vault path, `.md` optional. Obsidian takes only the path, so a bare
    /// name finds nothing.
    public static func file(named setting: String, resolver: LinkResolver) -> VaultItem? {
        let setting = setting.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !setting.isEmpty else { return nil }
        let file = resolver.file(atPath: setting) ?? resolver.file(atPath: setting + ".md")
        return file?.kind == .note ? file : nil
    }

    /// What inserting `template`, with its variables filled in already, does to `note`: the note's text with the
    /// template's properties merged into its own, and the rest of the template, which goes in at the caret.
    public static func insertion(of template: String, into note: String) -> (note: String, body: String) {
        (PropertyMerge.merging(template, into: note), String(Frontmatter.body(of: template)))
    }

    /// Where the template's body goes once its properties are in `merged`, and the body to insert there. The
    /// selection is the user's selection in `note`, moved with the text, in UTF-16 units. A selection in or before
    /// the properties moves to just after them, so the body never lands above a block the merge put at the top, or
    /// inside the YAML. When the editor hides heading markers, a caret at the start of a heading's text (where the
    /// editor keeps it, past the hidden `#`) moves to the start of the line, so the body goes above the heading
    /// instead of into it. In an empty heading the caret stays, so the body fills the heading in. A body that goes
    /// in right above a heading ends with the note's line break, so the heading keeps its own line. One that goes
    /// in right after a closing `---` with no line break, as in a note of only properties written by another tool,
    /// starts with one, so the block stays properties.
    public static func bodyPlacement(
        of body: String, at selection: NSRange, in note: String, merged: String, hidesHeadingMarkers: Bool
    ) -> (body: String, selection: NSRange) {
        var placed = movedSelection(selection, in: note, merged: merged)
        let lineBreak = note.contains("\r\n") ? "\r\n" : "\n"
        if !body.isEmpty, endsUnbrokenFrontmatter(merged, at: placed.location) {
            return (lineBreak + body, placed)
        }
        guard placed.length == 0 else { return (body, placed) }
        let headings = LivePreview.analyze(merged).blocks.filter {
            if case .heading = $0.kind { true } else { false }
        }
        if hidesHeadingMarkers,
           let heading = headings.first(where: { $0.markerRange.length > 0 && NSMaxRange($0.markerRange) == placed.location }),
           hasText(heading, in: merged) {
            placed.location = heading.range.location
        }
        let endsLine = body.isEmpty || body.last?.isNewline == true
        if !endsLine, headings.contains(where: { $0.range.location == placed.location }) {
            return (body + lineBreak, placed)
        }
        return (body, placed)
    }

    /// False for a heading with nothing after its `#`, as right after typing `## `.
    private static func hasText(_ heading: LivePreview.Block, in text: String) -> Bool {
        let afterMarker = NSRange(NSMaxRange(heading.markerRange)..<NSMaxRange(heading.range))
        return !(text as NSString).substring(with: afterMarker).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func movedSelection(_ selection: NSRange, in note: String, merged: String) -> NSRange {
        let oldBodyStart = bodyStart(of: note)
        let newBodyStart = bodyStart(of: merged)
        guard selection.location >= oldBodyStart else {
            return NSRange(location: newBodyStart, length: 0)
        }
        let shift = (merged as NSString).length - (note as NSString).length
        return NSRange(location: max(selection.location + shift, newBodyStart), length: selection.length)
    }

    /// True when `text` ends with the closing `---` of its frontmatter, with no line break after it, and
    /// `location` is right after that `---`.
    private static func endsUnbrokenFrontmatter(_ text: String, at location: Int) -> Bool {
        let end = (text as NSString).length
        return location == end && bodyStart(of: text) == end && end > 0 && text.last?.isNewline == false
    }

    /// Where the text after the frontmatter starts, in UTF-16 units.
    private static func bodyStart(of text: String) -> Int {
        guard let frontmatter = Frontmatter.find(in: text) else { return 0 }
        return text.utf16.distance(from: text.startIndex, to: frontmatter.blockRange.upperBound)
    }
}
