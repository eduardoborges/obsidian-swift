import Foundation

/// A value inside a base: a property, a formula result or a summary. Obsidian's formulas behave like
/// JavaScript, so truthiness, `+` on strings and number printing work the JavaScript way here too.
public enum BaseValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    /// A date property is local midnight, as in Obsidian. See `BaseDates`.
    case date(Date)
    case duration(BaseDuration)
    case list([BaseValue])
    /// A wikilink target, as written: `Ideias soltas`.
    case link(String)
    /// A file in the vault, by path.
    case file(String)
    case object([String: BaseValue])
    /// A regular expression written in a formula, like `/\./g`.
    case regex(pattern: String, flags: String)
    /// Markup from the `html()` function. See `HTMLLabel` for how a table shows it.
    case html(String)
    /// A formula that failed. Shown in its cell instead of a value.
    case error(String)

    /// Converts what Yams reads from YAML.
    init(yaml value: Any?) {
        switch value {
        case nil, is NSNull: self = .null
        case let bool as Bool: self = .bool(bool)
        case let int as Int: self = .number(Double(int))
        case let double as Double: self = .number(double)
        case let date as Date: self = .date(date)
        case let string as String:
            if string.hasPrefix("[["), string.hasSuffix("]]"), let link = InlineScanner.matches(in: string).first,
               case .wikiLink(let wikiLink) = link.kind {
                self = .link(wikiLink.target)
            } else {
                self = .string(string)
            }
        case let list as [Any]: self = .list(list.map { BaseValue(yaml: $0) })
        case let object as [String: Any]: self = .object(object.mapValues { BaseValue(yaml: $0) })
        default: self = .string(String(describing: value!))
        }
    }

    public var isTruthy: Bool {
        switch self {
        case .null, .error: false
        case .bool(let bool): bool
        case .number(let number): number != 0 && !number.isNaN
        case .string(let string): !string.isEmpty
        default: true
        }
    }

    /// Empty in the sense of the `Empty` and `Filled` summaries.
    public var isEmpty: Bool {
        switch self {
        case .null: true
        case .string(let string): string.isEmpty
        case .list(let list): list.isEmpty
        case .object(let object): object.isEmpty
        default: false
        }
    }

    /// How `toString()` and `+` print a value, the way JavaScript would.
    public var text: String {
        switch self {
        case .null: ""
        case .bool(let bool): bool ? "true" : "false"
        case .number(let number): Self.plain(number)
        case .string(let string): string
        case .date(let date): BaseDates.isMidnight(date) ? BaseDates.format(date, "YYYY-MM-DD") : BaseDates.format(date, "YYYY-MM-DD HH:mm")
        case .duration(let duration): duration.description
        case .list(let list): list.map(\.text).joined(separator: ", ")
        case .link(let target): target
        case .file(let path): (path as NSString).lastPathComponent
        case .object(let object): object.keys.sorted().map { "\($0): \(object[$0]!.text)" }.joined(separator: ", ")
        case .regex(let pattern, let flags): "/\(pattern)/\(flags)"
        case .html(let source): HTMLLabel.plainText(source)
        case .error(let message): message
        }
    }

    static func plain(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number > 0 ? "Infinity" : "-Infinity" }
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return String(number)
    }

    /// `==` in formulas. Numbers compare by value, everything else structurally.
    func equals(_ other: BaseValue) -> Bool {
        switch (self, other) {
        case (.link(let lhs), .string(let rhs)), (.string(let lhs), .link(let rhs)):
            LinkResolver.normalized(lhs) == LinkResolver.normalized(rhs)
        default:
            self == other
        }
    }

    /// `<` and friends. Values of different types don't compare, so every comparison is false.
    func compare(_ other: BaseValue) -> ComparisonResult? {
        switch (self, other) {
        case (.number(let lhs), .number(let rhs)): lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
        case (.string(let lhs), .string(let rhs)): lhs.localizedStandardCompare(rhs)
        case (.date(let lhs), .date(let rhs)): lhs.compare(rhs)
        case (.duration(let lhs), .duration(let rhs)): lhs.seconds < rhs.seconds ? .orderedAscending : lhs.seconds > rhs.seconds ? .orderedDescending : .orderedSame
        case (.bool(let lhs), .bool(let rhs)): lhs == rhs ? .orderedSame : (lhs ? .orderedDescending : .orderedAscending)
        default: nil
        }
    }
}

/// A span of time. Months stay apart from seconds because their length depends on the date they're added to.
public struct BaseDuration: Equatable, Sendable, CustomStringConvertible {
    public var months: Int = 0
    public var seconds: Double = 0

    /// `"1M"`, `"2h"`, `"1 week"`, `"1d 4h"`.
    init?(_ text: String) {
        let units: [(names: [String], months: Int, seconds: Double)] = [
            (["y", "year", "years"], 12, 0),
            (["M", "month", "months"], 1, 0),
            (["w", "week", "weeks"], 0, 7 * 86_400),
            (["d", "day", "days"], 0, 86_400),
            (["h", "hour", "hours"], 0, 3_600),
            (["m", "minute", "minutes"], 0, 60),
            (["s", "second", "seconds"], 0, 1),
        ]
        let matches = text.matches(of: /(?<amount>-?\d+(?:\.\d+)?)\s*(?<unit>[A-Za-z]+)/)
        guard !matches.isEmpty else { return nil }
        for match in matches {
            guard let amount = Double(match.amount), abs(amount) < 1e6,
                  let unit = units.first(where: { $0.names.contains(String(match.unit)) }) else { return nil }
            months += Int(amount) * unit.months
            seconds += amount * unit.seconds
        }
    }

    init(months: Int = 0, seconds: Double) {
        self.months = months
        self.seconds = seconds
    }

    func multiplied(by factor: Double) -> BaseDuration {
        let scaledMonths = Double(months) * factor
        return BaseDuration(months: scaledMonths.isFinite && abs(scaledMonths) < 1e6 ? Int(scaledMonths) : 0, seconds: seconds * factor)
    }

    public var description: String {
        if months != 0 { return "\(months) months" }
        let days = seconds / 86_400
        if days == days.rounded() { return "\(Int(days)) \(abs(days) == 1 ? "day" : "days")" }
        return "\(BaseValue.plain((seconds / 3_600 * 10).rounded() / 10)) hours"
    }
}

/// Dates in bases are read in local time, as Obsidian reads them with Moment: a date property is local
/// midnight, and `now().hour` is the hour the Mac's clock shows.
enum BaseDates {
    /// The time zone and locale dates are read in, and the clock `now()` reads. The app uses the Mac's.
    struct Context: Sendable {
        /// Gregorian, as Moment's is, in the local time zone.
        let calendar: Calendar
        let locale: Locale
        let now: @Sendable () -> Date

        init(timeZone: TimeZone, locale: Locale, now: @escaping @Sendable () -> Date) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            self.calendar = calendar
            self.locale = locale
            self.now = now
        }

        /// Follows the Mac when its time zone or language changes.
        static let system = Context(timeZone: .autoupdatingCurrent, locale: .autoupdatingCurrent, now: { Date() })
    }

    /// Tests run with their own time zone and clock through `$context.withValue`. A task-local value doesn't
    /// reach `DispatchQueue` workers, so the records `VaultIndex` builds always read dates in the Mac's zone.
    @TaskLocal static var context = Context.system

    static var calendar: Calendar { context.calendar }

    static func now() -> Date { context.now() }

    /// Compared with the start of the day rather than 00:00: where daylight saving time starts at midnight,
    /// that day begins at 01:00.
    static func isMidnight(_ date: Date) -> Bool {
        calendar.startOfDay(for: date) == date
    }

    static func today() -> Date {
        calendar.startOfDay(for: now())
    }

    /// What `date()` reads: `2026-11-01`, `2026-11-01 14:30:00`, or ISO 8601 like `2026-11-01T14:30`, with
    /// seconds, milliseconds and a zone (`Z`, `-03:00`) when it has them. A time without a zone is local, as
    /// Moment reads it. YAML timestamps fit too, so frontmatter dates come through here.
    static func parse(_ text: String) -> Date? {
        let pattern = /(?<year>[0-9]{4})-(?<month>[0-9]{1,2})-(?<day>[0-9]{1,2})(?:(?:[Tt]|[ \t]+)(?<hour>[0-9]{1,2}):(?<minute>[0-9]{2})(?::(?<second>[0-9]{2})(?:[.,](?<fraction>[0-9]+))?)?[ \t]*(?<zone>[Zz]|[+-][0-9]{1,2}(?::?[0-9]{2})?)?)?/
        guard let match = text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: pattern),
              let year = Int(match.year), let month = Int(match.month), let day = Int(match.day) else { return nil }
        let hour = match.hour.flatMap { Int($0) } ?? 0
        let minute = match.minute.flatMap { Int($0) } ?? 0
        let second = match.second.flatMap { Int($0) } ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }

        var calendar = calendar
        if let zone = match.zone {
            guard let offset = offset(String(zone)), let timeZone = TimeZone(secondsFromGMT: offset) else { return nil }
            calendar.timeZone = timeZone
        }
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        // The calendar rolls 31 November over to 1 December, which Moment calls an invalid date.
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day)
        else { return nil }
        let fraction = match.fraction.flatMap { Double("0." + $0) } ?? 0
        return date.addingTimeInterval(fraction)
    }

    /// `Z`, `-03:00`, `+0530` or `-3` in seconds east of UTC.
    private static func offset(_ zone: String) -> Int? {
        guard zone.uppercased() != "Z" else { return 0 }
        let sign = zone.hasPrefix("-") ? -1 : 1
        let digits = zone.dropFirst().filter { $0 != ":" }
        let hours = Int(digits.count > 2 ? digits.dropLast(2) : digits[...]) ?? 0
        let minutes = digits.count > 2 ? Int(digits.suffix(2)) ?? 0 : 0
        guard hours <= 18, minutes < 60 else { return nil }
        return sign * (hours * 3_600 + minutes * 60)
    }

    static func adding(_ duration: BaseDuration, to date: Date) -> Date {
        let shifted = calendar.date(byAdding: .month, value: duration.months, to: date) ?? date
        return shifted.addingTimeInterval(duration.seconds)
    }

    /// A Moment.js format string, like `YYYY-MM-DD`. See `MomentFormat`.
    static func format(_ date: Date, _ format: String) -> String {
        MomentFormat.string(from: date, format: format, calendar: calendar, locale: context.locale)
    }
}
