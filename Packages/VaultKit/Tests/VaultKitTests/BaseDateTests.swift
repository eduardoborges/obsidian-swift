import Foundation
import Testing
@testable import VaultKit

/// The zones every date test runs in: Brazil's, three hours behind UTC, and UTC.
let testZones = ["America/Sao_Paulo", "UTC"]

/// `time`, like `2026-11-30 23:30`, as the clock in `zone` shows it.
func instant(_ time: String, in zone: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: zone)
    formatter.dateFormat = time.count > 16 ? "yyyy-MM-dd HH:mm:ss" : time.count > 10 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
    return formatter.date(from: time)!
}

/// Runs `body` with bases reading dates in `zone`, in English, on a clock stopped at `now`, local time.
func inZone<T>(_ zone: String, at now: String = "2026-11-30 23:30", _ body: () throws -> T) rethrows -> T {
    let clock = instant(now, in: zone)
    let context = BaseDates.Context(timeZone: TimeZone(identifier: zone)!, locale: Locale(identifier: "en_US"), now: { clock })
    return try BaseDates.$context.withValue(context, operation: body)
}

/// A note with these frontmatter lines, read the way the index reads notes.
func note(_ frontmatter: String, name: String = "Nota", modified: Date? = nil) -> BaseRecord {
    BaseRecord(
        item: VaultItem(url: URL(filePath: "/vault/\(name).md"), path: "\(name).md", kind: .note, children: nil),
        text: "---\n\(frontmatter)\n---\n", size: 0, created: nil, modified: modified
    )
}

func evaluate(_ source: String, on record: BaseRecord? = nil) -> BaseValue {
    let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: record.map { [$0] } ?? [], resolver: LinkResolver(tree: []))
    return RowEvaluation(query: query, record: record).evaluate(source)
}

@Suite struct BaseDateTests {
    @Test(arguments: testZones) func readsTheClockInLocalTime(zone: String) {
        inZone(zone) {
            #expect(evaluate("now().hour") == .number(23))
            #expect(evaluate("now().day") == .number(30))
            #expect(evaluate("now().time()") == .string("23:30:00"))
            #expect(evaluate(#"now().format("YYYY-MM-DD HH:mm")"#) == .string("2026-11-30 23:30"))
            #expect(evaluate(#"today().format("YYYY-MM-DD HH:mm")"#) == .string("2026-11-30 00:00"))
            #expect(evaluate("today().hour") == .number(0))
            #expect(evaluate("now().date() == today()") == .bool(true))
            #expect(evaluate("now().timestamp") == .number(instant("2026-11-30 23:30", in: zone).timeIntervalSince1970 * 1_000))
        }
    }

    @Test(arguments: testZones) func readsDatePropertiesAsLocalMidnight(zone: String) {
        inZone(zone) {
            let record = note("vence: 2026-11-30")
            #expect(evaluate("vence == today()", on: record) == .bool(true))
            #expect(evaluate("vence.hour", on: record) == .number(0))
            #expect(evaluate("vence.day", on: record) == .number(30))
            #expect(evaluate("vence.toString()", on: record) == .string("2026-11-30"))
            #expect(evaluate(#"vence.format("D MMM YYYY")"#, on: record) == .string("30 Nov 2026"))
            #expect(evaluate("vence < now()", on: record) == .bool(true))
            #expect(evaluate("vence.date() == vence", on: record) == .bool(true))
        }
    }

    @Test(arguments: testZones) func flipsADatePropertyAtLocalMidnight(zone: String) {
        let record = inZone(zone) { note("vence: 2026-11-30") }
        inZone(zone, at: "2026-11-30 23:59") {
            #expect(evaluate("vence >= today()", on: record) == .bool(true))
            #expect(evaluate(#"vence > now() - "1d""#, on: record) == .bool(true))
        }
        inZone(zone, at: "2026-12-01 00:01") {
            #expect(evaluate("vence >= today()", on: record) == .bool(false))
            #expect(evaluate(#"vence > now() - "1d""#, on: record) == .bool(false))
        }
    }

    @Test(arguments: testZones) func readsTimesWithoutAZoneAsLocalTime(zone: String) {
        inZone(zone) {
            let record = note("inicio: 2026-11-30T14:30:00\nfim: 2026-11-30 22:15:00\nutc: 2026-11-30T14:30:00Z")
            #expect(evaluate(#"inicio.format("HH:mm")"#, on: record) == .string("14:30"))
            #expect(evaluate("fim.hour", on: record) == .number(22))
            #expect(evaluate("fim.toString()", on: record) == .string("2026-11-30 22:15"))
            // A zone, when the value has one, says which instant it is.
            #expect(evaluate("utc.hour", on: record) == .number(zone == "UTC" ? 14 : 11))
        }
    }

    @Test(arguments: testZones) func readsFileDatesInLocalTime(zone: String) {
        inZone(zone) {
            let record = note("", modified: instant("2026-12-01 02:30", in: "UTC"))
            let expected = zone == "UTC" ? "2026-12-01 02:30" : "2026-11-30 23:30"
            #expect(evaluate(#"file.mtime.format("YYYY-MM-DD HH:mm")"#, on: record) == .string(expected))
        }
    }

    @Test(arguments: testZones) func writesDatesBackAsTheyWereRead(zone: String) {
        inZone(zone) {
            let record = note("dia: 2026-11-30\nhora: 2026-11-30T14:30:00")
            #expect(record.properties["dia"].map(YAMLText.scalar) == "2026-11-30")
            #expect(record.properties["hora"].map(YAMLText.scalar) == "2026-11-30T14:30:00")
            #expect(record.properties["dia"]?.editingText == "2026-11-30")
            #expect(record.properties["hora"]?.editingText == "2026-11-30 14:30")
            #expect(PropertyType.inferred(forKey: "dia", from: [record.properties["dia"]!]) == .date)
            #expect(PropertyType.inferred(forKey: "hora", from: [record.properties["hora"]!]) == .dateTime)
        }
    }

    /// In 2018 Brazil started daylight saving time at midnight on 4 November, so that day began at 01:00.
    @Test func keepsADateThatBeginsAfterMidnightADate() {
        inZone("America/Sao_Paulo") {
            let record = note("dia: 2018-11-04")
            #expect(evaluate("dia.toString()", on: record) == .string("2018-11-04"))
            #expect(PropertyType.inferred(forKey: "dia", from: [record.properties["dia"]!]) == .date)
            #expect(record.properties["dia"].map(YAMLText.scalar) == "2018-11-04")
        }
    }

    @Test(arguments: testZones) func parsesDatesAndTimes(zone: String) {
        inZone(zone) {
            func shown(_ text: String) -> BaseValue {
                evaluate("date(\"\(text)\").format(\"YYYY-MM-DD HH:mm:ss.SSS\")")
            }
            #expect(shown("2025-12-31") == .string("2025-12-31 00:00:00.000"))
            #expect(shown("2025-12-31 23:59:58") == .string("2025-12-31 23:59:58.000"))
            #expect(shown("2025-12-31T23:59") == .string("2025-12-31 23:59:00.000"))
            #expect(shown("2025-12-31T23:59:58") == .string("2025-12-31 23:59:58.000"))
            #expect(shown("2025-12-31T23:59:58.250") == .string("2025-12-31 23:59:58.250"))
            #expect(shown("2026-1-5 7:05") == .string("2026-01-05 07:05:00.000"))

            // With a zone the text names one instant, shown in local time.
            let isUTC = zone == "UTC"
            #expect(shown("2025-12-31T23:59:58Z") == .string(isUTC ? "2025-12-31 23:59:58.000" : "2025-12-31 20:59:58.000"))
            #expect(shown("2025-12-31T23:59:58.5+00:00") == .string(isUTC ? "2025-12-31 23:59:58.500" : "2025-12-31 20:59:58.500"))
            #expect(shown("2025-12-31T20:59-03:00") == .string(isUTC ? "2025-12-31 23:59:00.000" : "2025-12-31 20:59:00.000"))
            #expect(shown("2025-12-31T23:59+0530") == .string(isUTC ? "2025-12-31 18:29:00.000" : "2025-12-31 15:29:00.000"))
        }
    }

    /// Obsidian's `date()` gives nothing back for a missing value or for text that isn't a date, so a formula
    /// built on it leaves the cell empty.
    @Test func givesNothingForTextThatIsntADate() {
        inZone("UTC") {
            for text in ["", "amanhã", "2025-13-01", "2025-02-32", "2025-12-31 24:01", "2025-12-31T23:60", "31/12/2025", "2025-12-31 23", "2026-11-30T14:30+053", "2025123"] {
                #expect(evaluate("date(\"\(text)\")") == .null, "\(text)")
            }
            #expect(evaluate("date(missing)") == .null)
            #expect(evaluate("(date(due) - today()).days.round(0)", on: note("titulo: Sem prazo")) == .null)
            #expect(evaluate("date(5)") == .error("date() reads text, not a number"))
            #expect(evaluate(#"date(" 2025-12-31 ") == date("2025-12-31")"#) == .bool(true))
        }
    }

    /// As JavaScript's `Date` reads them: a day up to 31 rolls over into the next month, 24:00 ends the day, and
    /// bare digits are a date or a date and time.
    @Test(arguments: testZones) func readsDatesTheWayJavaScriptDoes(zone: String) {
        inZone(zone) {
            func shown(_ text: String) -> BaseValue {
                evaluate("date(\"\(text)\").format(\"YYYY-MM-DD HH:mm\")")
            }
            #expect(shown("2025-02-30") == .string("2025-03-02 00:00"))
            #expect(shown("2025-12-31 24:00") == .string("2026-01-01 00:00"))
            #expect(shown("20251231") == .string("2025-12-31 00:00"))
            #expect(shown("202512312359") == .string("2025-12-31 23:59"))
        }
    }

    /// Obsidian reads text beside a date or a duration in a comparison as one, and text with only a date
    /// matches any time on that day.
    @Test(arguments: testZones) func comparesDatesAndDurationsWithText(zone: String) {
        inZone(zone) {
            let record = note("data: 2026-11-01", modified: instant("2026-11-20 10:00", in: zone))
            #expect(evaluate(#"data == "2026-11-01""#, on: record) == .bool(true))
            #expect(evaluate(#""2026-11-01" == data"#, on: record) == .bool(true))
            #expect(evaluate(#"now() == "2026-11-30""#) == .bool(true))
            #expect(evaluate(#"now() == "2026-11-30 23:30""#) == .bool(true))
            #expect(evaluate(#"now() != "2026-11-29""#) == .bool(true))
            #expect(evaluate(#"data > "2026-01-01""#, on: record) == .bool(true))
            #expect(evaluate(#"data < "2026-11-01 12:00""#, on: record) == .bool(true))
            #expect(evaluate(#"(now() - file.mtime) < "30d""#, on: record) == .bool(true))
            #expect(evaluate(#"(now() - file.mtime) > "1 week""#, on: record) == .bool(true))
            #expect(evaluate(#"data == "amanhã""#, on: record) == .bool(false))
        }
    }

    /// A formula can push a date past what a JavaScript date holds, and that gives an error value.
    @Test func refusesDatesPastWhatJavaScriptHolds() {
        inZone("UTC") {
            for formula in [
                #"(today() + duration("1d") * 1000000000000).format("YYYY")"#,
                #"(today() + duration("1d") * 1000000000000).toString()"#,
                #"(today() - duration("1d") * 1000000000000) + "!""#,
                #"(now() + duration("1s") * 100000000000000000).millisecond"#,
            ] {
                #expect(evaluate(formula) == .error("The date is out of range"), "\(formula)")
            }
            #expect(evaluate(#"(date("1970-01-01") + duration("1d") * 100000000).format("YYYY-MM-DD")"#) == .string("275760-09-13"))
        }
    }

    /// Fields and formats cut a date down to whole milliseconds, so they agree on its day.
    @Test func keepsTheLastMillisecondOnItsDay() {
        inZone("America/Sao_Paulo") {
            let record = note("e: 2026-11-30T23:59:59.9996")
            #expect(evaluate("e.day", on: record) == .number(30))
            #expect(evaluate("e.millisecond", on: record) == .number(999))
            #expect(evaluate(#"e.format("DD HH:mm:ss.SSS")"#, on: record) == .string("30 23:59:59.999"))
            #expect(evaluate("e.toString()", on: record) == .string("2026-11-30 23:59"))
        }
    }

    /// Moment's `fromNow()`, which Obsidian's `relative()` calls. The clock reads 2026-11-30 23:30.
    @Test(arguments: testZones) func describesDatesRelativeToTheClock(zone: String) {
        inZone(zone) {
            #expect(evaluate(#"(now() - "2h").relative()"#) == .string("2 hours ago"))
            #expect(evaluate(#"(now() + "1h").relative()"#) == .string("in an hour"))
            #expect(evaluate("now().relative()") == .string("a few seconds ago"))
            #expect(evaluate("today().relative()") == .string("a day ago"))
            #expect(evaluate(#"(today() + "25d").relative()"#) == .string("in 24 days"))
            #expect(evaluate(#"date("2027-03-01").relative()"#) == .string("in 3 months"))
            #expect(evaluate(#"date("2026-01-15").relative()"#) == .string("a year ago"))
            #expect(evaluate(#"date("2020-03-01").relative()"#) == .string("7 years ago"))
        }
    }
}

@Suite struct BaseDurationTests {
    @Test(arguments: testZones) func countsDaysUntilADate(zone: String) {
        inZone(zone) {
            for (due, days) in [("2026-12-05", 5), ("2026-11-30", 0), ("2026-11-25", -5)] {
                #expect(evaluate("(date(due) - today()).days.round(0)", on: note("due: \(due)")) == .number(Double(days)), "\(due)")
            }
            #expect(evaluate("(now() - today()).hours") == .number(23.5))
            #expect(evaluate("(now() - today()).minutes") == .number(1_410))
            #expect(evaluate("(now() - today()).seconds") == .number(84_600))
            #expect(evaluate("(now() - today()).milliseconds") == .number(84_600_000))
            #expect(evaluate(#"duration("36h").days"#) == .number(1.5))
            #expect(evaluate(#"duration("2w").days"#) == .number(14))
        }
    }

    /// Obsidian's fields, each the whole duration in its unit as Moment's `diff` measures it. Years and months
    /// count calendar months, so `.years.floor()` is an age. The clock reads 2026-11-30 23:30.
    @Test(arguments: testZones) func readsEveryFieldOfADuration(zone: String) {
        inZone(zone) {
            let age = note("nascimento: 1990-05-10")
            #expect(evaluate("(today() - nascimento).years.floor()", on: age) == .number(36))
            #expect(evaluate("(today() - nascimento).years.round(4)", on: age) == .number(36.5618))
            #expect(evaluate("(today() - nascimento).months.round(4)", on: age) == .number(438.7419))
            #expect(evaluate("(today() - nascimento).weeks.round(4)", on: age) == .number(1907.5714))
            #expect(evaluate("(today() - nascimento).days", on: age) == .number(13_353))
            #expect(evaluate(#"duration("1y").years"#) == .number(1))
            #expect(evaluate(#"duration("1y").months"#) == .number(12))
            #expect(evaluate(#"duration("1M").months"#) == .number(1))
            #expect(evaluate(#"duration("2w").weeks"#) == .number(2))
            #expect(evaluate(#"(date("2026-11-10") - date("2026-11-01")).weeks"#) == .number(9.0 / 7))
            #expect(evaluate(#"duration("1d").fortnights"#) == .null)
        }
    }

    /// On 1 March 2027 New York is 13 days from moving its clocks forward, so 30 days ahead hold 719 hours.
    @Test func countsDaysOnTheClockAcrossADaylightSavingChange() {
        inZone("America/New_York", at: "2027-03-01 12:00") {
            #expect(evaluate(#"duration("30d").days"#) == .number(30))
            #expect(evaluate(#"duration("30d").hours"#) == .number(719))
            #expect(evaluate(#"duration("30d") == duration("720h")"#) == .bool(true))
        }
    }

    /// Half an hour before the clocks skip 2:00, adding one hour or two to now lands on 3:30 either way. `==` and `<`
    /// still agree on the pair.
    @Test func agreesOnEqualityAndOrderBeforeAClockSkips() {
        inZone("America/New_York", at: "2027-03-14 01:30") {
            #expect(evaluate(#"duration("1h") < duration("2h")"#) == .bool(true))
            #expect(evaluate(#"duration("1h") == duration("2h")"#) == .bool(false))
            #expect(evaluate(#"duration("60m") == duration("1h")"#) == .bool(true))
        }
    }

    @Test func subtractsAndDividesDurations() {
        inZone("UTC") {
            #expect(evaluate(#"(duration("1d") - duration("6h")).hours"#) == .number(18))
            #expect(evaluate(#"(duration("1d") / 4).hours"#) == .number(6))
            #expect(evaluate(#"(duration("3d") / 2).hours"#) == .number(36))
            // What doesn't make a whole month carries into days.
            #expect(evaluate(#"(duration("1M") / 2).days.round(2)"#) == .number(15.22))
            #expect(evaluate(#"(duration("1M") * 0.5).days.round(2)"#) == .number(15.22))
            #expect(evaluate(#"(duration("1y") / 24).days.round(2)"#) == .number(15.22))
            #expect(evaluate(#"(duration("3M") / 2).days.round(2)"#) == .number(45.22))
            #expect(evaluate(#"(duration("1d") * 2 - duration("12h")).hours"#) == .number(36))
            guard case .error = evaluate(#"duration("1d") / 0"#) else {
                Issue.record("dividing by 0 should be an error")
                return
            }
        }
    }

    /// Obsidian prints a duration with Moment's `humanize()`, and its thresholds decide the unit. The clock
    /// reads 2026-11-30 23:30.
    @Test(arguments: testZones) func describesDurationsInWords(zone: String) {
        inZone(zone) {
            let words = [
                "1s": "a few seconds", "44s": "a few seconds", "45s": "a minute", "89s": "a minute", "90s": "2 minutes",
                "44m": "44 minutes", "45m": "an hour", "89m": "an hour", "90m": "2 hours", "21h": "21 hours",
                "22h": "a day", "35h": "a day", "36h": "2 days", "25d": "25 days", "26d": "a month", "45d": "a month",
                "46d": "2 months", "10M": "10 months", "11M": "a year", "17M": "a year", "18M": "2 years",
                "2y": "2 years", "-25d": "25 days", "0s": "a few seconds",
            ]
            for (text, expected) in words {
                #expect(evaluate("duration(\"\(text)\").toString()") == .string(expected), "\(text)")
            }
            #expect(evaluate(#"(today() - date("2024-02-01")).toString()"#) == .string("3 years"))
            #expect(evaluate(#"(today() - date("2026-11-29")).toString()"#) == .string("a day"))
            #expect(evaluate(#"(date("2026-12-26") - today()).toString()"#) == .string("a month"))
            #expect(evaluate(#"(duration("1M") / 2).toString()"#) == .string("15 days"))
            #expect(evaluate(#""faltam " + (date("2026-12-05") - today())"#) == .string("faltam 5 days"))
            let query = BaseQuery(base: try! BaseFile.parse(""), basePath: "", records: [], resolver: LinkResolver(tree: []))
            let range = query.summary("Range", of: [evaluate(#"date("2026-02-01")"#), evaluate(#"date("2026-11-01")"#)])
            #expect(range.text == "9 months")
        }
    }

    /// New York left daylight saving time on 1 November 2026, so the 9 days after it hold 217 hours.
    @Test func describesDaysAcrossADaylightSavingChange() {
        inZone("America/New_York") {
            #expect(evaluate(#"(date("2026-11-10") - date("2026-11-01")).toString()"#) == .string("9 days"))
            #expect(evaluate(#"(date("2026-11-10") - date("2026-11-01")).hours"#) == .number(217))
        }
    }

    /// Obsidian lays a duration from now to compare it or read its fields, so on 30 November a month is the
    /// 30 days to 30 December, and in January it's 31.
    @Test func comparesDurationsThatCountMonths() {
        inZone("UTC", at: "2027-01-15 12:00") {
            #expect(evaluate(#"duration("1M") == duration("31d")"#) == .bool(true))
            #expect(evaluate(#"duration("1M") > duration("30d")"#) == .bool(true))
            #expect(evaluate(#"duration("1M").days"#) == .number(31))
        }
        inZone("UTC") {
            #expect(evaluate(#"duration("1M") > duration("29d")"#) == .bool(true))
            #expect(evaluate(#"duration("1M") == duration("30d")"#) == .bool(true))
            #expect(evaluate(#"duration("1M") < duration("31d")"#) == .bool(true))
            #expect(evaluate(#"duration("1y") == duration("365d")"#) == .bool(true))
            #expect(evaluate(#"duration("13M") == duration("395d")"#) == .bool(true))
            #expect(evaluate(#"duration("1d") == duration("24h")"#) == .bool(true))
            #expect(evaluate(#"duration("1M").days"#) == .number(30))
            #expect(evaluate(#"duration("1y").days"#) == .number(365))
            #expect(evaluate(#"duration("2M").days"#) == .number(61))
        }
    }

    @Test(arguments: testZones) func addsDurationsToDates(zone: String) {
        inZone(zone) {
            #expect(evaluate(#"(date("2024-12-01") + "1M" + "4h" + "3m").format("YYYY-MM-DD HH:mm:ss")"#) == .string("2025-01-01 04:03:00"))
            // A day the month doesn't have rolls over into the next, as JavaScript's setMonth does.
            #expect(evaluate(#"(date("2026-01-31") + "1M").format("YYYY-MM-DD")"#) == .string("2026-03-03"))
            #expect(evaluate(#"(date("2026-03-31") + "1M").toString()"#) == .string("2026-05-01"))
            #expect(evaluate(#"(date("2026-03-31") - "1M").toString()"#) == .string("2026-03-03"))
            #expect(evaluate(#"(date("2024-02-29") + "1y").toString()"#) == .string("2025-03-01"))
            #expect(evaluate(#"(date("2026-12-31") - "1y").toString()"#) == .string("2025-12-31"))
            #expect(evaluate(#"(date("2026-11-30") + "1.5d").format("YYYY-MM-DD HH:mm")"#) == .string("2026-12-01 12:00"))
            #expect(evaluate(#"(today() + "7d").toString()"#) == .string("2026-12-07"))
            #expect(evaluate(#"(today() - duration("1w")).toString()"#) == .string("2026-11-23"))
        }
    }

    /// Brazil started daylight saving time at midnight on 4 November 2018, so that day was 23 hours long.
    /// Obsidian moves hours on the clock, as JavaScript's setHours does.
    @Test func addsTimeOnTheClockAcrossADaylightSavingChange() {
        inZone("America/Sao_Paulo") {
            #expect(evaluate(#"(date("2018-11-03 12:00") + "1d").format("YYYY-MM-DD HH:mm")"#) == .string("2018-11-04 12:00"))
            #expect(evaluate(#"(date("2018-11-03") + "1d").toString()"#) == .string("2018-11-04"))
            #expect(evaluate(#"(date("2018-11-03 12:00") + "24h").format("YYYY-MM-DD HH:mm")"#) == .string("2018-11-04 12:00"))
            // 00:30 on the 4th never happened, so the clock moves on to 01:30.
            #expect(evaluate(#"(date("2018-11-03 23:30") + "1h").format("YYYY-MM-DD HH:mm")"#) == .string("2018-11-04 01:30"))
            #expect(evaluate(#"(date("2018-11-03") + (date("2018-11-05") - date("2018-11-04"))).format("YYYY-MM-DD HH:mm")"#) == .string("2018-11-03 23:00"))
            // The 4th runs from 01:00 to midnight.
            #expect(evaluate(#"(date("2018-11-05") - date("2018-11-04")).hours"#) == .number(23))
            #expect(evaluate(#"(date("2018-11-04") - date("2018-11-03")).hours"#) == .number(24))
        }
    }
}
