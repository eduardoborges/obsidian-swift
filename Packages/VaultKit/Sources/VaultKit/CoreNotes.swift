import Foundation

/// Where the Daily notes and Unique note creator plugins put their notes. Dates are written in local time, as
/// Moment writes them in Obsidian, so a note made at 23:30 is named after that day, not the one in UTC.
public enum CoreNotes {
    /// The vault path of the daily note for `date`: the settings' folder, then the date in their format, which
    /// can hold folders too, as in `YYYY/MM/YYYY-MM-DD`.
    public static func dailyNotePath(
        for date: Date, settings: DailyNoteSettings, timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) -> String {
        path(dailyNoteName(for: date, settings: settings, timeZone: timeZone, locale: locale), in: settings.folder)
    }

    /// The daily note's name for `date`, without `.md`: the date in the settings' format, trimmed as Obsidian
    /// trims it. It's also the template's `{{title}}`, folders and all.
    public static func dailyNoteName(
        for date: Date, settings: DailyNoteSettings, timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) -> String {
        MomentFormat.string(from: date, format: settings.format, timeZone: timeZone, locale: locale)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The vault path a unique note made at `date` takes, before any number that makes it free: the settings'
    /// folder, then the time in their format, `202611302130` by default.
    public static func uniqueNotePath(
        for date: Date, settings: UniqueNoteSettings, timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) -> String {
        let name = MomentFormat.string(from: date, format: settings.format, timeZone: timeZone, locale: locale)
        return path(name, in: settings.folder)
    }

    /// The vault path of the note `name` in `folder`, `""` being the vault folder.
    public static func path(_ name: String, in folder: String) -> String {
        let name = name.split(separator: "/").joined(separator: "/")
        return (folder.isEmpty ? name : "\(folder)/\(name)") + ".md"
    }

    /// `path`, or `Name 1.md`, `Name 2.md` and so on when a file is there, as Obsidian numbers a name that's taken.
    /// `isTaken` gets each vault path in turn.
    public static func freePath(for path: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(path) else { return path }
        let ext = (path as NSString).pathExtension
        let stem = ext.isEmpty ? path : String(path.dropLast(ext.count + 1))
        var number = 1
        while true {
            let candidate = "\(stem) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }
}
