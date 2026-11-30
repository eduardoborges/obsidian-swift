import Foundation
import Testing
@testable import VaultKit

/// How the table draws values.
@Suite struct BaseCellDisplayTests {
    @Test func showsADatetimeWithItsLocalTime() {
        let locale = Locale(identifier: "en_GB")
        inZone("America/Sao_Paulo") {
            let evening = BaseDates.parse("2026-11-01T21:30")!
            let shown = BaseValue.date(evening).shownText(locale: locale)
            #expect(shown.contains("1 Nov 2026"))
            #expect(shown.contains("21:30"))
            // A date-only property is local midnight, which shows no time.
            #expect(BaseValue.date(BaseDates.parse("2026-11-01")!).shownText(locale: locale) == "1 Nov 2026")
        }
        // The same instant in UTC is past midnight, on the next day.
        inZone("UTC") {
            let shown = BaseValue.date(instant("2026-11-01 21:30", in: "America/Sao_Paulo")).shownText(locale: locale)
            #expect(shown.contains("2 Nov 2026"))
            #expect(shown.hasSuffix(" 0:30"))
        }
    }
}
