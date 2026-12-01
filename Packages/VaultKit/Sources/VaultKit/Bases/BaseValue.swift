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
    /// A wikilink, with the heading and display text it was written with.
    case link(BaseLink)
    /// A web address, from `link("https://obsidian.md")` or a property that holds one. Text methods work on
    /// it, as on the address.
    case url(String, display: BaseLink.Display? = nil)
    /// A file in the vault, by path.
    case file(String)
    /// An image from `image()`: a file's path in the vault, or a web address.
    case image(String)
    /// An icon from `icon()`, by its Lucide name: `arrow-right`.
    case icon(String)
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
        // YAML's `.nan`. A cell would print it as "NaN".
        case let double as Double: self = double.isNaN ? .error("Not a number") : .number(double)
        case let date as Date: self = .date(date)
        case let string as String:
            // Only a value that is one whole link: `[[A]] and [[B]]` is text.
            if string.hasPrefix("[["), string.hasSuffix("]]"), let link = InlineScanner.matches(in: string).first,
               link.range == string.startIndex..<string.endIndex, case .wikiLink(let wikiLink) = link.kind {
                self = .link(BaseLink(wikiLink))
            } else if Self.isWebAddress(string) {
                self = .url(string)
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

    var isError: Bool {
        if case .error = self { true } else { false }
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
        case .link(let link): link.target
        case .url(let address, _): address
        case .file(let path): (path as NSString).lastPathComponent
        case .image(let source): source
        case .icon(let name): name
        case .object(let object): object.keys.sorted().map { "\($0): \(object[$0]!.text)" }.joined(separator: ", ")
        case .regex(let pattern, let flags): "/\(pattern)/\(flags)"
        case .html(let source): HTMLLabel.plainText(source)
        case .error(let message): message
        }
    }

    /// Whether the text is a web address, like `https://obsidian.md`: a scheme, `://`, and no blanks. Obsidian
    /// reads a property that holds one as a URL.
    static func isWebAddress(_ text: String) -> Bool {
        text.contains("://") && text.wholeMatch(of: webAddressPattern) != nil
    }

    nonisolated(unsafe) private static let webAddressPattern = /[A-Za-z][A-Za-z0-9+.-]*:\/\/\S+/

    /// What JavaScript's `Number()` reads in `text`: a decimal number, `0x`, `0o` or `0b` digits, or
    /// `Infinity`, with blanks around it allowed. Blank text is 0. Anything else gives `nil`, where JavaScript
    /// gives NaN.
    static func javaScriptNumber(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "": return 0
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where trimmed.lowercased().hasPrefix(prefix) {
            // `UInt64(_:radix:)` takes a sign too, as in `0x+1F`, which JavaScript doesn't.
            let digits = trimmed.dropFirst(2)
            guard digits.allSatisfy(\.isHexDigit) else { return nil }
            return UInt64(digits, radix: radix).map { Double($0) }
        }
        // Swift's own reader also takes `nan`, `inf` and hexadecimal fractions, which JavaScript doesn't.
        guard trimmed.allSatisfy({ "0123456789+-.eE".contains($0) }) else { return nil }
        return Double(trimmed)
    }

    /// The value with text shaped like `2026-11-01` or `2026-11-01T14:30` read as a date, in lists and objects too.
    /// Obsidian reads a note's properties this way whatever type the vault gives them, so a quoted date or one
    /// without seconds, which YAML leaves as text, sorts and formats like a date.
    func readingDateText() -> BaseValue {
        switch self {
        case .string(let text): BaseDates.parseDateText(text).map(BaseValue.date) ?? self
        case .list(let items): .list(items.map { $0.readingDateText() })
        case .object(let object): .object(object.mapValues { $0.readingDateText() })
        default: self
        }
    }

    /// An error in place of NaN, which a cell would print as "NaN". JavaScript gives NaN for `0 / 0`.
    func replacingNaN(with message: @autoclosure () -> String) -> BaseValue {
        if case .number(let number) = self, number.isNaN { return .error(message()) }
        return self
    }

    static func plain(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number > 0 ? "Infinity" : "-Infinity" }
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return String(number)
    }

    /// The file a value stands for, `this` included.
    var filePath: String? {
        if case .file(let path) = self { path } else { nil }
    }

    /// `==` in formulas. Numbers compare by value, everything else structurally, except links: as in Obsidian,
    /// two links are equal when they point to the same file, or when neither points anywhere and they're
    /// written the same, and a link equals a file, or `this`, when it points to it. `resolve` gives the path
    /// of the file a link points to.
    func equals(_ other: BaseValue, resolve: (BaseLink) -> String?) -> Bool {
        switch (self, other) {
        case (.link(let lhs), .link(let rhs)):
            switch (resolve(lhs), resolve(rhs)) {
            case (let lhs?, let rhs?): return lhs == rhs
            case (nil, nil): return lhs.writtenTarget == rhs.writtenTarget
            default: return false
            }
        case (.link(let link), .file), (.file, .link(let link)):
            let path = filePath ?? other.filePath
            return path != nil && resolve(link) == path
        // A URL compares by its address, with text too, whatever it shows.
        case (.url(let lhs, _), .url(let rhs, _)), (.url(let lhs, _), .string(let rhs)), (.string(let lhs), .url(let rhs, _)):
            return lhs == rhs
        case (.link(let link), .string(let text)), (.string(let text), .link(let link)):
            return LinkResolver.normalized(link.target) == LinkResolver.normalized(text)
        case (.date(let date), .string(let text)), (.string(let text), .date(let date)):
            // Obsidian reads the text as a date, and a date without a time matches any time on that day.
            guard let other = BaseDates.parseDateText(text) else { return false }
            return text.utf8.count == 10 ? BaseDates.calendar.isDate(date, inSameDayAs: other) : date == other
        case (.duration(let lhs), .duration(let rhs)):
            // Equal when `<` and `>` find neither larger, so `1d` equals `24h`.
            return lhs == rhs || compare(other) == .orderedSame
        default:
            return self == other
        }
    }

    /// `<` and friends. Values of different types don't compare, so every comparison is false. A URL compares
    /// as its address.
    func compare(_ other: BaseValue) -> ComparisonResult? {
        switch (self, other) {
        case (.url(let address, _), _): BaseValue.string(address).compare(other)
        case (_, .url(let address, _)): compare(.string(address))
        case (.number(let lhs), .number(let rhs)): lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
        case (.string(let lhs), .string(let rhs)): lhs.localizedStandardCompare(rhs)
        case (.date(let lhs), .date(let rhs)): lhs.compare(rhs)
        case (.duration(let lhs), .duration(let rhs)):
            // Without months or days the seconds alone decide the order, so a sort over date differences skips the calendar.
            (lhs.months, lhs.days, rhs.months, rhs.days) == (0, 0, 0, 0)
                ? (lhs.seconds < rhs.seconds ? .orderedAscending : lhs.seconds > rhs.seconds ? .orderedDescending : .orderedSame)
                : lhs.lengthFromNow.flatMap { lhs in rhs.lengthFromNow.map { rhs in
                    lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
                } }
        case (.bool(let lhs), .bool(let rhs)): lhs == rhs ? .orderedSame : (lhs ? .orderedDescending : .orderedAscending)
        default: nil
        }
    }
}

/// A span of time, kept as months, days and seconds apart, since each moves a different field of a date. See
/// `BaseDates.adding`.
public struct BaseDuration: Equatable, Sendable, CustomStringConvertible {
    public var months: Int = 0
    public var days: Int = 0
    public var seconds: Double = 0

    /// `"1M"`, `"2h"`, `"1 week"`, `"1d 4h"`.
    init?(_ text: String) {
        let units: [(names: [String], months: Int, days: Double, seconds: Double)] = [
            (["y", "year", "years"], 12, 0, 0),
            (["M", "month", "months"], 1, 0, 0),
            (["w", "week", "weeks"], 0, 7, 0),
            (["d", "day", "days"], 0, 1, 0),
            (["h", "hour", "hours"], 0, 0, 3_600),
            (["m", "minute", "minutes"], 0, 0, 60),
            (["s", "second", "seconds"], 0, 0, 1),
        ]
        let matches = text.matches(of: /(?<amount>-?\d+(?:\.\d+)?)\s*(?<unit>[A-Za-z]+)/)
        guard !matches.isEmpty else { return nil }
        for match in matches {
            guard let amount = Double(match.amount), abs(amount) < 1e6,
                  let unit = units.first(where: { $0.names.contains(String(match.unit)) }) else { return nil }
            months += Int(amount) * unit.months
            add(days: amount * unit.days)
            seconds += amount * unit.seconds
        }
    }

    init(months: Int = 0, days: Int = 0, seconds: Double) {
        self.months = months
        self.days = days
        self.seconds = seconds
    }

    /// Whole days stay days, and the rest of a fraction of a day becomes seconds. A day count too large for a
    /// calendar goes into seconds too.
    private mutating func add(days amount: Double) {
        let whole = amount.rounded(.towardZero)
        guard abs(whole) < 1e9 else {
            seconds += amount * 86_400
            return
        }
        days += Int(whole)
        seconds += (amount - whole) * 86_400
    }

    /// `nil` when the factor isn't finite or the months grow past what a date can take. A fraction of a month
    /// becomes days, at Moment's average of 146097 / 4800 days a month, so half of `1M` is about 15 days.
    func multiplied(by factor: Double) -> BaseDuration? {
        let scaledMonths = Double(months) * factor
        guard factor.isFinite, abs(scaledMonths) < 1e6 else { return nil }
        let wholeMonths = scaledMonths.rounded(.towardZero)
        var scaled = BaseDuration(months: Int(wholeMonths), seconds: seconds * factor)
        scaled.add(days: Double(days) * factor + (scaledMonths - wholeMonths) * 146_097 / 4_800)
        return scaled
    }

    var negated: BaseDuration {
        BaseDuration(months: -months, days: -days, seconds: -seconds)
    }

    static func + (lhs: BaseDuration, rhs: BaseDuration) -> BaseDuration {
        BaseDuration(months: lhs.months + rhs.months, days: lhs.days + rhs.days, seconds: lhs.seconds + rhs.seconds)
    }

    /// The length as Moment's `valueOf()` counts it, with a month as 30 days and a year as 365.
    var milliseconds: Double {
        seconds * 1_000 + Double(days) * 86_400_000 + Double(months % 12) * 2_592_000_000 + Double(months / 12) * 31_536_000_000
    }

    /// The length from now to now plus the duration, which Obsidian compares durations by, so a month is as long
    /// as the month ahead. `nil` when that end is past what a date can hold.
    var lengthFromNow: Double? {
        let now = BaseDates.now()
        return BaseDates.adding(self, to: now).map { $0.timeIntervalSince(now) * 1_000 }
    }

    /// As Obsidian prints a duration, with Moment's `humanize()`: "a day", "9 days", "3 years".
    public var description: String {
        MomentDuration.humanize(months: Double(months), days: Double(days), milliseconds: seconds * 1_000)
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
    /// seconds, milliseconds and a zone (`Z`, `-03:00`) when it has them, and the bare digits `20261101` and
    /// `202611011430`. A time without a zone is local, as Obsidian reads it. YAML timestamps fit too, so
    /// frontmatter dates come through here.
    ///
    /// With `rollingOver` off it takes only what a date picker could pick: a day the month has and a time before
    /// 24:00. Cells read typed dates this way, so 30 February typed there is a typo, not 2 March.
    static func parse(_ text: String, rollingOver: Bool = true) -> Date? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Most text a formula or a property hands over isn't a date, and the pattern costs far more than this.
        guard let first = text.utf8.first, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first) else { return nil }
        if let fields = digitFields(text) { return date(from: fields, in: calendar, rollingOver: rollingOver) }
        guard let match = text.wholeMatch(of: datePattern),
              let year = Int(match.year), let month = Int(match.month), let day = Int(match.day) else { return nil }
        let hour = match.hour.flatMap { Int($0) } ?? 0
        let minute = match.minute.flatMap { Int($0) } ?? 0
        let second = match.second.flatMap { Int($0) } ?? 0
        let fraction = match.fraction.flatMap { Double("0." + $0) } ?? 0
        // JavaScript's `Date` takes any day up to 31 and rolls it over, so 30 February is 2 March, and 24:00 is
        // the midnight that ends the day.
        guard (1...12).contains(month), (1...31).contains(day), (0...59).contains(minute), (0...59).contains(second),
              (0...23).contains(hour) || (hour == 24 && minute == 0 && second == 0 && fraction == 0) else { return nil }

        var calendar = calendar
        if let zone = match.zone {
            guard let offset = offset(String(zone)), let timeZone = TimeZone(secondsFromGMT: offset) else { return nil }
            calendar.timeZone = timeZone
        }
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return date(from: components, in: calendar, rollingOver: rollingOver)?.addingTimeInterval(fraction)
    }

    /// The date `fields` name. A field past its range rolls over into the next, as in JavaScript's `Date`.
    /// Without `rollingOver`, a field out of range or a day the month lacks gives nil. The time itself isn't
    /// compared, because one that daylight saving skips moves forward and isn't a typo.
    private static func date(from fields: DateComponents, in calendar: Calendar, rollingOver: Bool) -> Date? {
        guard let date = calendar.date(from: fields) else { return nil }
        guard !rollingOver else { return date }
        let isInRange = (0...23).contains(fields.hour ?? 0) && (0...59).contains(fields.minute ?? 0)
            && (0...59).contains(fields.second ?? 0)
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return isInRange && day == DateComponents(year: fields.year, month: fields.month, day: fields.day) ? date : nil
    }

    /// Text in the two shapes Obsidian turns into a date when a property holds it: `2026-11-01`, and a date
    /// with a time like `2026-11-01T14:30` or `2026-11-01 14:30:05.250-03:00`. Unlike `parse`, it doesn't
    /// take one-digit months, blanks around the text or bare digits.
    static func parseDateText(_ text: String) -> Date? {
        guard text.utf8.count >= 10, let first = text.utf8.first, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first),
              text.wholeMatch(of: dateTextPattern) != nil else { return nil }
        return parse(text)
    }

    nonisolated(unsafe) private static let dateTextPattern = /[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[ T][0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]{1,9})?)?(?:Z|[+-][0-9]{2}(?::?[0-9]{2})?)?)?/

    /// Obsidian's `date()` also reads eight digits as a date and twelve as a date and time, with JavaScript's
    /// `new Date(year, month, day, hour, minute)`.
    private static func digitFields(_ text: String) -> DateComponents? {
        guard text.count == 8 || text.count == 12, text.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) })
        else { return nil }
        let digits = Array(text)
        func number(_ range: Range<Int>) -> Int { Int(String(digits[range]))! }
        return DateComponents(
            year: number(0..<4), month: number(4..<6), day: number(6..<8),
            hour: text.count == 12 ? number(8..<10) : 0, minute: text.count == 12 ? number(10..<12) : 0
        )
    }

    /// Built once: a regex literal inside a function is compiled again on every call.
    nonisolated(unsafe) private static let datePattern = /(?<year>[0-9]{4})-(?<month>[0-9]{1,2})-(?<day>[0-9]{1,2})(?:(?:[Tt]|[ \t]+)(?<hour>[0-9]{1,2}):(?<minute>[0-9]{2})(?::(?<second>[0-9]{2})(?:[.,](?<fraction>[0-9]+))?)?[ \t]*(?<zone>[Zz]|[+-](?:[0-9]{2}(?::?[0-9]{2})?|[0-9]))?)?/

    /// The zone a date and time is written with, like `Z` or `-03:00`, or nil for a date or a time without one.
    static func zone(of text: String) -> String? {
        text.trimmingCharacters(in: .whitespaces).wholeMatch(of: datePattern)?.zone.map(String.init)
    }

    /// `date` as the clock in `zone` shows it, followed by `zone`: `2026-11-01T14:30:00Z`.
    static func format(_ date: Date, inZone zone: String) -> String? {
        guard let offset = offset(zone), let timeZone = TimeZone(secondsFromGMT: offset) else { return nil }
        var calendar = calendar
        calendar.timeZone = timeZone
        return MomentFormat.string(from: date, format: "YYYY-MM-DDTHH:mm:ss", calendar: calendar, locale: context.locale) + zone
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

    /// As Obsidian adds a duration: it moves the fields of the local date with JavaScript's setters, the month,
    /// then the day, then the time. A day the new month doesn't have rolls over, so 31 January plus a month is
    /// 3 March. The time moves on the clock, so 24 hours after noon is noon the next day even across a daylight
    /// saving change. `nil` when the result is a date JavaScript can't hold, which Obsidian shows as invalid.
    static func adding(_ duration: BaseDuration, to date: Date) -> Date? {
        guard abs(duration.seconds) < 1e15 else { return nil }
        var fields = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: date)
        guard let wholeSecond = calendar.date(from: fields) else { return nil }
        let wholeSeconds = duration.seconds.rounded(.towardZero)
        // The calendar rolls a day, hour or second past its range over into the next, as JavaScript does.
        fields.month! += duration.months
        fields.day! += duration.days
        fields.second! += Int(wholeSeconds)
        guard let moved = calendar.date(from: fields) else { return nil }
        let shifted = moved.addingTimeInterval(date.timeIntervalSince(wholeSecond) + duration.seconds - wholeSeconds)
        return MomentFormat.wholeMilliseconds(of: shifted) == nil ? nil : shifted
    }

    static let outOfRange = "The date is out of range"

    /// A Moment.js format string, like `YYYY-MM-DD`. See `MomentFormat`.
    static func format(_ date: Date, _ format: String) -> String {
        MomentFormat.string(from: date, format: format, calendar: calendar, locale: context.locale)
    }
}
