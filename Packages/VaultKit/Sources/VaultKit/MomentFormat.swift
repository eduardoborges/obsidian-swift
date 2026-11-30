import Foundation
import Synchronization

/// Writes a date with a Moment.js format string like `YYYY-MM-DD` or `D [de] MMMM`, as Obsidian does for
/// `format()` in bases and for the names of daily notes. The date is read in local time, as Moment reads it.
///
/// Month and weekday names come from `locale`. Obsidian takes them from its own language setting, which the
/// vault doesn't store, so the Mac's language is the closest match. Numbers always use ASCII digits.
public enum MomentFormat {
    public static func string(
        from date: Date, format: String, timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return string(from: date, format: format, calendar: calendar, locale: locale)
    }

    /// `calendar` must be Gregorian. Its time zone decides the local time.
    static func string(from date: Date, format: String, calendar: Calendar, locale: Locale) -> String {
        // What Moment writes for a date JavaScript can't hold.
        guard let parts = Parts(date: date, calendar: calendar) else { return "Invalid date" }
        var output = ""
        for piece in pieces(of: format) {
            switch piece {
            case .literal(let text): output += text
            case .token(let token): output += value(of: token, parts, locale: locale)
            }
        }
        return output
    }

    // MARK: Tokens

    enum Piece: Equatable, Sendable {
        case literal(String)
        case token(String)
    }

    /// The tokens this file writes. Moment's others (`w`, `e` and `gg` for locale weeks, `N` for eras, `z` for
    /// zone names) come out as their letters.
    private static let supported: Set<String> = [
        "Y", "YY", "YYYY", "YYYYY", "YYYYYY", "Q", "Qo", "M", "MM", "Mo", "MMM", "MMMM",
        "D", "DD", "Do", "DDD", "DDDD", "DDDo", "d", "do", "dd", "ddd", "dddd", "E", "W", "WW", "Wo", "GG", "GGGG", "GGGGG",
        "H", "HH", "h", "hh", "k", "kk", "Hmm", "Hmmss", "hmm", "hmmss", "m", "mm", "s", "ss",
        "S", "SS", "SSS", "SSSS", "SSSSS", "SSSSSS", "SSSSSSS", "SSSSSSSS", "SSSSSSSSS", "a", "A", "X", "x", "Z", "ZZ",
    ]

    /// Formulas format every row with the same few strings, so each one is split into tokens once.
    private static let cache = Mutex<[String: [Piece]]>([:])

    static func pieces(of format: String) -> [Piece] {
        if let cached = cache.withLock({ $0[format] }) { return cached }
        // Moment's own `formattingTokens`, from `src/lib/format/format.js`: `[text]` is literal, a backslash makes
        // the token after it literal, and the first token listed that fits wins.
        let tokenPattern = /(\[[^\[]*\])|(\\)?([Hh]mm(ss)?|Mo|MM?M?M?|Do|DDDo|DD?D?D?|ddd?d?|do?|w[o|w]?|W[o|W]?|Qo?|N{1,5}|YYYYYY|YYYYY|YYYY|YY|y{2,4}|yo?|gg(ggg?)?|GG(GGG?)?|e|E|a|A|hh?|HH?|kk?|mm?|ss?|S{1,9}|x|X|zz?|ZZ?|.)/
        var pieces: [Piece] = []
        var rest = format[...]
        for match in format.matches(of: tokenPattern) {
            // Moment drops what its pattern skips, which is only line breaks. This keeps them.
            if rest.startIndex < match.range.lowerBound {
                pieces.append(.literal(String(format[rest.startIndex..<match.range.lowerBound])))
            }
            rest = format[match.range.upperBound...]
            let text = String(format[match.range])
            if match.output.1 == nil, match.output.2 == nil, supported.contains(text) {
                pieces.append(.token(text))
            } else {
                pieces.append(.literal(removingFormatting(text)))
            }
        }
        if !rest.isEmpty { pieces.append(.literal(String(rest))) }
        cache.withLock { cache in
            if cache.count > 500 { cache.removeAll() }
            cache[format] = pieces
        }
        return pieces
    }

    /// Moment's `removeFormattingTokens`: `[text]` loses its brackets, and anything else its backslashes.
    private static func removingFormatting(_ text: String) -> String {
        if let open = text.firstIndex(of: "["), text.index(after: open) < text.endIndex {
            var inner = text[...]
            if inner.first == "[" { inner = inner.dropFirst() }
            if inner.last == "]" { inner = inner.dropLast() }
            return String(inner)
        }
        return text.replacingOccurrences(of: "\\", with: "")
    }

    // MARK: Values

    private struct Parts {
        let date: Date
        let calendar: Calendar
        /// Since 1970.
        let milliseconds: Int64
        let year, month, day, hour, minute, second, millisecond: Int
        /// 0 for Sunday, as Moment counts.
        let weekday: Int

        init?(date: Date, calendar: Calendar) {
            guard let milliseconds = MomentFormat.wholeMilliseconds(of: date) else { return nil }
            let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
            self.date = date
            self.calendar = calendar
            self.milliseconds = milliseconds
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            year = components.year ?? 0
            month = components.month ?? 1
            day = components.day ?? 1
            hour = components.hour ?? 0
            minute = components.minute ?? 0
            second = components.second ?? 0
            weekday = (components.weekday ?? 1) - 1
            millisecond = Int(((milliseconds % 1000) + 1000) % 1000)
        }

        var isoWeek: (week: Int, year: Int) {
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = calendar.timeZone
            let components = iso.dateComponents([.weekOfYear, .yearForWeekOfYear], from: date)
            return (components.weekOfYear ?? 1, components.yearForWeekOfYear ?? year)
        }
    }

    /// The date as JavaScript holds it: whole milliseconds since 1970, cut down rather than rounded, so 23:59:59.9996
    /// stays on its day. `nil` past the 100 million days either side of 1970 that a JavaScript date reaches.
    static func wholeMilliseconds(of date: Date) -> Int64? {
        // Rounded to the microsecond first, so `.042` read from text doesn't come out as `.041999`.
        let microseconds = (date.timeIntervalSince1970 * 1_000_000).rounded()
        guard abs(microseconds) <= 8.64e18 else { return nil }
        return Int64((microseconds / 1_000).rounded(.down))
    }

    private static func value(of token: String, _ parts: Parts, locale: Locale) -> String {
        let hour12 = parts.hour % 12 == 0 ? 12 : parts.hour % 12
        switch token {
        case "Y": return parts.year <= 9999 ? padded(parts.year, 4) : "+\(parts.year)"
        case "YY": return padded(parts.year % 100, 2)
        case "YYYY": return padded(parts.year, 4)
        case "YYYYY": return padded(parts.year, 5)
        case "YYYYYY": return padded(parts.year, 6, sign: true)
        case "Q": return String((parts.month + 2) / 3)
        case "Qo": return names(for: locale).ordinal((parts.month + 2) / 3)
        case "M": return String(parts.month)
        case "MM": return padded(parts.month, 2)
        case "Mo": return names(for: locale).ordinal(parts.month)
        case "MMM": return names(for: locale).shortMonths[parts.month - 1]
        case "MMMM": return names(for: locale).months[parts.month - 1]
        case "D": return String(parts.day)
        case "DD": return padded(parts.day, 2)
        case "Do": return names(for: locale).ordinal(parts.day)
        case "DDD", "DDDD", "DDDo":
            let dayOfYear = parts.calendar.ordinality(of: .day, in: .year, for: parts.date) ?? 1
            return token == "DDD" ? String(dayOfYear) : token == "DDDD" ? padded(dayOfYear, 3) : names(for: locale).ordinal(dayOfYear)
        case "d": return String(parts.weekday)
        case "do": return names(for: locale).ordinal(parts.weekday)
        case "dd": return names(for: locale).shortestWeekdays[parts.weekday]
        case "ddd": return names(for: locale).shortWeekdays[parts.weekday]
        case "dddd": return names(for: locale).weekdays[parts.weekday]
        case "E": return String(parts.weekday == 0 ? 7 : parts.weekday)
        case "W": return String(parts.isoWeek.week)
        case "WW": return padded(parts.isoWeek.week, 2)
        case "Wo": return names(for: locale).ordinal(parts.isoWeek.week)
        case "GG": return padded(parts.isoWeek.year % 100, 2)
        case "GGGG": return padded(parts.isoWeek.year, 4)
        case "GGGGG": return padded(parts.isoWeek.year, 5)
        case "H": return String(parts.hour)
        case "HH": return padded(parts.hour, 2)
        case "h": return String(hour12)
        case "hh": return padded(hour12, 2)
        case "k": return String(parts.hour == 0 ? 24 : parts.hour)
        case "kk": return padded(parts.hour == 0 ? 24 : parts.hour, 2)
        case "Hmm": return String(parts.hour) + padded(parts.minute, 2)
        case "Hmmss": return String(parts.hour) + padded(parts.minute, 2) + padded(parts.second, 2)
        case "hmm": return String(hour12) + padded(parts.minute, 2)
        case "hmmss": return String(hour12) + padded(parts.minute, 2) + padded(parts.second, 2)
        case "m": return String(parts.minute)
        case "mm": return padded(parts.minute, 2)
        case "s": return String(parts.second)
        case "ss": return padded(parts.second, 2)
        case "a": return parts.hour < 12 ? "am" : "pm"
        case "A": return parts.hour < 12 ? "AM" : "PM"
        case "X": return String(parts.milliseconds >= 0 ? parts.milliseconds / 1000 : (parts.milliseconds - 999) / 1000)
        case "x": return String(parts.milliseconds)
        case "Z", "ZZ":
            let offset = parts.calendar.timeZone.secondsFromGMT(for: parts.date) / 60
            let sign = offset < 0 ? "-" : "+"
            return sign + padded(abs(offset) / 60, 2) + (token == "Z" ? ":" : "") + padded(abs(offset) % 60, 2)
        default:
            if token.allSatisfy({ $0 == "S" }) {
                // `S` is tenths of a second, `SS` hundredths, `SSS` milliseconds, and longer runs add zeros.
                let digits = padded(parts.millisecond, 3)
                return token.count <= 3 ? String(digits.prefix(token.count)) : digits + String(repeating: "0", count: token.count - 3)
            }
            return token
        }
    }

    /// Moment's `zeroFill`.
    private static func padded(_ number: Int, _ length: Int, sign: Bool = false) -> String {
        let digits = String(abs(number))
        let prefix = number < 0 ? "-" : sign ? "+" : ""
        return prefix + String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }

    // MARK: Names

    private struct Names: Sendable {
        let months: [String]
        let shortMonths: [String]
        /// From Sunday, like Moment's `d`.
        let weekdays: [String]
        let shortWeekdays: [String]
        /// Moment's `dd`, like `Su`. CLDR's short weekday width is the same idea.
        let shortestWeekdays: [String]
        /// 0 through 366, enough for every ordinal token.
        let ordinals: [String]

        func ordinal(_ number: Int) -> String {
            ordinals.indices.contains(number) ? ordinals[number] : String(number)
        }

        init(locale: Locale) {
            let formatter = DateFormatter()
            formatter.locale = locale
            // The locale's own calendar may be Persian or Hebrew, with months of its own.
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .gmt
            months = formatter.monthSymbols
            shortMonths = formatter.shortMonthSymbols
            weekdays = formatter.weekdaySymbols
            shortWeekdays = formatter.shortWeekdaySymbols
            formatter.dateFormat = "EEEEEE"
            // 1 January 2023, noon UTC, was a Sunday.
            shortestWeekdays = (0..<7).map { formatter.string(from: Date(timeIntervalSince1970: 1_672_574_400 + Double($0) * 86_400)) }
            let ordinal = NumberFormatter()
            ordinal.locale = locale
            ordinal.numberStyle = .ordinal
            ordinals = (0...366).map { ordinal.string(from: NSNumber(value: $0)) ?? String($0) }
        }
    }

    private static let namesByLocale = Mutex<[String: Names]>([:])

    private static func names(for locale: Locale) -> Names {
        if let cached = namesByLocale.withLock({ $0[locale.identifier] }) { return cached }
        let built = Names(locale: locale)
        namesByLocale.withLock { $0[locale.identifier] = built }
        return built
    }
}
