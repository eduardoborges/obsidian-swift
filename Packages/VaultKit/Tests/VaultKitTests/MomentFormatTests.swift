import Foundation
import Testing
@testable import VaultKit

@Suite struct MomentFormatTests {
    let english = Locale(identifier: "en_US")
    let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!

    /// A Monday evening, local time in `zone`.
    func evening(in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 5, second: 9))!
        return date.addingTimeInterval(0.042)
    }

    func format(_ format: String, _ date: Date? = nil, zone: TimeZone? = nil, locale: Locale? = nil) -> String {
        let zone = zone ?? saoPaulo
        return MomentFormat.string(from: date ?? evening(in: zone), format: format, timeZone: zone, locale: locale ?? english)
    }

    @Test func writesNumbers() {
        #expect(format("YYYY-MM-DD HH:mm:ss.SSS") == "2026-11-30 23:05:09.042")
        #expect(format("YY M D H m s") == "26 11 30 23 5 9")
        #expect(format("h:mm A, hh a, k") == "11:05 PM, 11 pm, 23")
        #expect(format("Q d E DDD DDDD") == "4 1 1 334 334")
        #expect(format("S SS SSSS") == "0 04 0420")
        #expect(format("Hmm hmmss") == "2305 110509")
    }

    @Test func readsTheTimeInTheZoneGiven() {
        let instant = evening(in: saoPaulo)
        #expect(format("YYYY-MM-DD HH:mm Z", instant, zone: saoPaulo) == "2026-11-30 23:05 -03:00")
        #expect(format("YYYY-MM-DD HH:mm ZZ", instant, zone: .gmt) == "2026-12-01 02:05 +0000")
        #expect(format("X x", instant, zone: .gmt) == "1796090709 1796090709042")
        #expect(format("X", instant, zone: saoPaulo) == "1796090709")
    }

    @Test func namesMonthsAndWeekdaysInTheLocale() {
        #expect(format("dddd, MMMM Do") == "Monday, November 30th")
        #expect(format("ddd MMM dd") == "Mon Nov Mo")
        #expect(format("Mo Qo DDDo do") == "11th 4th 334th 1st")
        let portuguese = Locale(identifier: "pt_BR")
        #expect(format("dddd, D [de] MMMM", locale: portuguese) == "segunda-feira, 30 de novembro")
        #expect(format("Do", locale: portuguese) == "30º")
        #expect(format("MMMM", locale: Locale(identifier: "en_US@calendar=persian")) == "November")
    }

    @Test func countsIsoWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = saoPaulo
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        #expect(format("GGGG-[W]WW", newYear) == "2026-W53")
        #expect(format("W Wo GG", newYear) == "53 53rd 26")
        #expect(format("GGGG-[W]WW") == "2026-W49")
    }

    @Test func keepsLiteralText() {
        #expect(format("[Today is] dddd") == "Today is Monday")
        #expect(format("YYYY-MM-DDTHH:mm") == "2026-11-30T23:05")
        #expect(format(#"\Y\Y YYYY"#) == "YY 2026")
        #expect(format("[YYYY] [[MM]]") == "YYYY [MM]")
        // Letters Moment doesn't treat as tokens stay as they are.
        #expect(format("YYYY.MM.DD, ID: T-1") == "2026.11.30, I30: T-1")
        #expect(format("") == "")
        #expect(format("YYYY [") == "2026 [")
    }

    /// A JavaScript date holds whole milliseconds and reaches 100 million days either side of 1970.
    @Test func writesDatesAsJavaScriptHoldsThem() {
        let lastInstant = evening(in: .gmt).addingTimeInterval(3_290.9576)
        #expect(format("DD HH:mm:ss.SSS", lastInstant, zone: .gmt) == "30 23:59:59.999")
        #expect(format("YYYY", Date(timeIntervalSince1970: 8.64e12), zone: .gmt) == "275760")
        #expect(format("YYYY", Date(timeIntervalSince1970: 8.64e12 + 1), zone: .gmt) == "Invalid date")
        #expect(format("x", Date(timeIntervalSince1970: -1e20), zone: .gmt) == "Invalid date")
    }

    @Test func padsLikeMoment() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let early = calendar.date(from: DateComponents(year: 987, month: 3, day: 4, hour: 0, minute: 7, second: 0))!
        #expect(format("YYYY YY Y MM DD HH h k", early, zone: .gmt) == "0987 87 0987 03 04 00 12 24")
    }
}
