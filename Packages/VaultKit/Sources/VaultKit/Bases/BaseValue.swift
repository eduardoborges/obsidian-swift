import Foundation

/// A value inside a base: a property, a formula result or a summary. Obsidian's formulas behave like
/// JavaScript, so truthiness, `+` on strings and number printing work the JavaScript way here too.
public enum BaseValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    /// Dates from properties have no time zone, so they're kept as UTC midnight.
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

/// Dates in bases are calendar dates, so the math runs in UTC to keep `2026-11-01` from turning into the 31st.
enum BaseDates {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    static func isMidnight(_ date: Date) -> Bool {
        calendar.dateComponents([.hour, .minute, .second], from: date) == DateComponents(hour: 0, minute: 0, second: 0)
    }

    /// Today's local date, at UTC midnight like the dates read from properties.
    static func today() -> Date {
        let local = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return calendar.date(from: local) ?? Date()
    }

    /// `"2026-11-01"` or `"2026-11-01 14:30:00"`, read as a local date and time.
    static func parse(_ text: String) -> Date? {
        let pattern = /(?<y>\d{4})-(?<m>\d{1,2})-(?<d>\d{1,2})(?:[ T](?<h>\d{1,2}):(?<min>\d{2})(?::(?<s>\d{2}))?)?/
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        let components = DateComponents(
            year: Int(match.y), month: Int(match.m), day: Int(match.d),
            hour: match.h.flatMap { Int($0) } ?? 0, minute: match.min.flatMap { Int($0) } ?? 0, second: match.s.flatMap { Int($0) } ?? 0
        )
        return calendar.date(from: components)
    }

    static func adding(_ duration: BaseDuration, to date: Date) -> Date {
        let shifted = calendar.date(byAdding: .month, value: duration.months, to: date) ?? date
        return shifted.addingTimeInterval(duration.seconds)
    }

    /// The Moment.js tokens people use most: `YYYY`, `YY`, `MM`, `M`, `DD`, `D`, `HH`, `H`, `mm`, `ss`.
    static func format(_ date: Date, _ format: String) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let tokens: [(String, String)] = [
            ("YYYY", String(format: "%04d", parts.year ?? 0)),
            ("YY", String(format: "%02d", (parts.year ?? 0) % 100)),
            ("MM", String(format: "%02d", parts.month ?? 0)),
            ("M", String(parts.month ?? 0)),
            ("DD", String(format: "%02d", parts.day ?? 0)),
            ("D", String(parts.day ?? 0)),
            ("HH", String(format: "%02d", parts.hour ?? 0)),
            ("H", String(parts.hour ?? 0)),
            ("mm", String(format: "%02d", parts.minute ?? 0)),
            ("ss", String(format: "%02d", parts.second ?? 0)),
        ]
        var output = ""
        var rest = Substring(format)
        scanning: while !rest.isEmpty {
            for (token, value) in tokens where rest.hasPrefix(token) {
                output += value
                rest = rest.dropFirst(token.count)
                continue scanning
            }
            output.append(rest.removeFirst())
        }
        return output
    }
}
