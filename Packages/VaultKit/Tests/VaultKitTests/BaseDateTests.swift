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

    @Test func refusesTextThatIsntADate() {
        inZone("UTC") {
            for text in ["", "amanhã", "2025-02-30", "2025-13-01", "2025-12-31 24:00", "2025-12-31T23:60", "31/12/2025", "2025-12-31 23"] {
                guard case .error = evaluate("date(\"\(text)\")") else {
                    Issue.record("\(text) should not be a date")
                    continue
                }
            }
            #expect(evaluate(#"date(" 2025-12-31 ") == date("2025-12-31")"#) == .bool(true))
        }
    }

    @Test func describesDatesRelativeToTheClock() {
        inZone("America/Sao_Paulo") {
            #expect(evaluate(#"(now() - "2h").relative()"#) == .string("2 hours ago"))
        }
    }
}
