import Foundation

/// Where the Daily notes and Unique note creator plugins put their notes. Dates are written in local time, as
/// Moment writes them in Obsidian, so a note made at 23:30 is named after that day, not the one in UTC.
public enum CoreNotes {
    /// The daily note's name for `date`, without `.md`: the date in the settings' format, which can hold folders
    /// too, as in `YYYY/MM/YYYY-MM-DD`, trimmed as Obsidian trims it. It's also the template's `{{title}}`.
    public static func dailyNoteName(
        for date: Date, settings: DailyNoteSettings, timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) -> String {
        MomentFormat.string(from: date, format: settings.format, timeZone: timeZone, locale: locale)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The name a unique note made at `date` takes, as the Unique note creator picks it: the time in the settings'
    /// format, `202611302130` by default. While a file in the vault has a name that starts with it, the time moves
    /// on by the smallest unit that changes the name, a minute for the default format. `isTaken` gets each name in
    /// turn. Nil when no unit up to a year changes the name, as for a format without the time.
    public static func uniqueNoteName(
        for date: Date, settings: UniqueNoteSettings, timeZone: TimeZone = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent, isTaken: (String) -> Bool = { _ in false }
    ) -> String? {
        let name = { (date: Date) in MomentFormat.string(from: date, format: settings.format, timeZone: timeZone, locale: locale) }
        let wanted = name(date)
        guard isTaken(wanted) else { return wanted }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let units: [Calendar.Component] = [.minute, .hour, .day, .weekOfYear, .month, .year]
        guard let unit = units.first(where: { unit in
            calendar.date(byAdding: unit, value: 1, to: date).map(name) != wanted
        }) else { return nil }
        var steps = 1
        while let later = calendar.date(byAdding: unit, value: steps, to: date) {
            let candidate = name(later)
            if !isTaken(candidate) { return candidate }
            steps += 1
        }
        return nil
    }

    /// The folder a plugin puts its notes in: the one its settings name, or else the vault's Default location for
    /// new notes, as Obsidian works it out with no file open.
    public static func folder(_ setting: String, config: VaultConfig, tree: [VaultItem]) -> String {
        setting.isEmpty ? config.app.newNoteLocation.folder(currentFile: nil, in: tree) : setting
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
