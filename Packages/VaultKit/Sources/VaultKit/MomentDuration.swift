import Foundation

/// Lengths of time in words, as Moment writes them: `humanize()` for a duration, which is how Obsidian prints one,
/// and `fromNow()` for a date's `relative()`. The words are English, Moment's default. Obsidian uses its own
/// language setting, which the vault doesn't store.
enum MomentDuration {
    /// Moment's `duration({ months, days, milliseconds }).humanize()`, with its default thresholds: "a few seconds",
    /// "an hour", "9 days", "3 years". The sign goes away, so 25 days ago and 25 days ahead both read "25 days".
    static func humanize(months: Double, days: Double, milliseconds: Double) -> String {
        words(months: months, days: days, milliseconds: milliseconds)
    }

    /// Moment's `fromNow()`: "2 hours ago", "in 3 months".
    static func fromNow(_ date: Date, now: Date, calendar: Calendar) -> String {
        // Moment counts whole calendar months from the earlier date, then the milliseconds left over.
        var (months, milliseconds) = date > now
            ? monthsAndRest(from: now, to: date, calendar: calendar)
            : monthsAndRest(from: date, to: now, calendar: calendar)
        if date <= now { (months, milliseconds) = (-months, -milliseconds) }
        let words = words(months: months, days: 0, milliseconds: milliseconds)
        // Moment's `valueOf()`, which counts a month as 30 days and a year as 365.
        let length = milliseconds + months.truncatingRemainder(dividingBy: 12) * 2_592e6 + (months / 12).rounded(.towardZero) * 31_536e6
        return length > 0 ? "in \(words)" : "\(words) ago"
    }

    /// Moment's `diff(start, unit, true)` for the time from `start` to `end`: `years`, `months`, `weeks`, `days`,
    /// `hours`, `minutes`, `seconds` or `milliseconds`. `nil` for any other name.
    static func difference(from start: Date, to end: Date, in unit: String, calendar: Calendar) -> Double? {
        let milliseconds = end.timeIntervalSince(start) * 1_000
        // Days and weeks leave out a daylight saving change in between, so a day stays a day on the clock.
        let zoneShift = Double(calendar.timeZone.secondsFromGMT(for: start) - calendar.timeZone.secondsFromGMT(for: end)) * 1_000
        switch unit {
        case "years": return monthDifference(from: end, to: start, calendar: calendar) / 12
        case "months": return monthDifference(from: end, to: start, calendar: calendar)
        case "weeks": return (milliseconds - zoneShift) / 604_800_000
        case "days": return (milliseconds - zoneShift) / 86_400_000
        case "hours": return milliseconds / 3_600_000
        case "minutes": return milliseconds / 60_000
        case "seconds": return milliseconds / 1_000
        case "milliseconds": return milliseconds
        default: return nil
        }
    }

    /// Moment's `monthDiff(a, b)`: whole months from `a` to `b`, plus the part of the month around `b` that's
    /// left, negated, so a later `a` gives a positive count.
    private static func monthDifference(from a: Date, to b: Date, calendar: Calendar) -> Double {
        let dayA = calendar.component(.day, from: a), dayB = calendar.component(.day, from: b)
        // Moment counts from the date later in its month, so a month end lands on the shorter month's end.
        if dayA < dayB { return -monthDifference(from: b, to: a, calendar: calendar) }
        let from = calendar.dateComponents([.year, .month], from: a)
        let to = calendar.dateComponents([.year, .month], from: b)
        let whole = (to.year! - from.year!) * 12 + (to.month! - from.month!)
        func shifted(_ count: Int) -> Date { calendar.date(byAdding: .month, value: count, to: a) ?? a }
        let anchor = shifted(whole)
        let adjust = b < anchor
            ? b.timeIntervalSince(anchor) / anchor.timeIntervalSince(shifted(whole - 1))
            : b.timeIntervalSince(anchor) / shifted(whole + 1).timeIntervalSince(anchor)
        let months = -(Double(whole) + adjust)
        return months == 0 ? 0 : months
    }

    /// Moment's `relativeTime`, which reads each part of the duration without its sign.
    private static func words(months: Double, days: Double, milliseconds: Double) -> String {
        let months = abs(months), days = abs(days), milliseconds = abs(milliseconds)
        // Moment's `as()`. Counting seconds up to days, a month is 146097 / 4800 days rounded to a whole day.
        // Counting months and years, days turn into months at that exact rate.
        let wholeDays = days + round(months * 146_097 / 4_800)
        let seconds = round(wholeDays * 86_400 + milliseconds / 1_000)
        let minutes = round(wholeDays * 1_440 + milliseconds / 60_000)
        let hours = round(wholeDays * 24 + milliseconds / 3_600_000)
        let dayCount = round(wholeDays + milliseconds / 86_400_000)
        let monthCount = round(months + (days + milliseconds / 86_400_000) * 4_800 / 146_097)
        let years = round((months + (days + milliseconds / 86_400_000) * 4_800 / 146_097) / 12)

        if seconds <= 44 { return "a few seconds" }
        if minutes <= 1 { return "a minute" }
        if minutes < 45 { return "\(Int(minutes)) minutes" }
        if hours <= 1 { return "an hour" }
        if hours < 22 { return "\(Int(hours)) hours" }
        if dayCount <= 1 { return "a day" }
        if dayCount < 26 { return "\(Int(dayCount)) days" }
        if monthCount <= 1 { return "a month" }
        if monthCount < 11 { return "\(Int(monthCount)) months" }
        if years <= 1 { return "a year" }
        return years < 1e15 ? "\(Int(years)) years" : "\(BaseValue.plain(years)) years"
    }

    /// Moment's `positiveMomentsDifference`: whole months from `start`, short of `end`, and what's left.
    private static func monthsAndRest(from start: Date, to end: Date, calendar: Calendar) -> (months: Double, milliseconds: Double) {
        let from = calendar.dateComponents([.year, .month], from: start)
        let to = calendar.dateComponents([.year, .month], from: end)
        var months = (to.year! - from.year!) * 12 + (to.month! - from.month!)
        // Adding months keeps the day of the month, or the month's last day when it's shorter, as Moment's `add` does.
        func shifted(_ count: Int) -> Date { calendar.date(byAdding: .month, value: count, to: start) ?? start }
        if shifted(months) > end { months -= 1 }
        return (Double(months), end.timeIntervalSince(shifted(months)) * 1_000)
    }

    /// JavaScript's `Math.round`, which rounds halves up, where Swift's rounds them away from zero.
    private static func round(_ value: Double) -> Double {
        (value + 0.5).rounded(.down)
    }
}
