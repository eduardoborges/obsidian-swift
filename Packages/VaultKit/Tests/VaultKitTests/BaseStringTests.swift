import Foundation
import Testing
@testable import VaultKit

/// String functions as Obsidian's help describes them, where they differ from JavaScript's.
@Suite struct BaseStringTests {
    @Test func replacesEveryMatchOfATextPattern() {
        #expect(evaluate(#""a:b:c:d".replace(":", "-")"#) == .string("a-b-c-d"))
        #expect(evaluate(#""1.234.567,89".replace(".", "")"#) == .string("1234567,89"))
        // A regex still replaces only its first match without the `g` flag.
        #expect(evaluate(#""a:b:c:d".replace(/:/, "-")"#) == .string("a-b:c:d"))
        #expect(evaluate(#""a:b:c:d".replace(/:/g, "-")"#) == .string("a-b-c-d"))
        #expect(evaluate(#""John Smith".replace(/(\w+) (\w+)/, "$2, $1")"#) == .string("Smith, John"))
    }

    @Test func capitalizesTheFirstLetterOfEachWord() {
        #expect(evaluate(#""hello world".title()"#) == .string("Hello World"))
        #expect(evaluate(#""hello wORLD".title()"#) == .string("Hello WORLD"))
        #expect(evaluate(#""(olá) são-paulo  ação".title()"#) == .string("(Olá) São-paulo  Ação"))
        #expect(evaluate(#""2nd place".title()"#) == .string("2nd Place"))
    }

    @Test func escapesHTML() {
        #expect(evaluate(#"escapeHTML("<b>Tom & \"Jerry\"</b> 'x'")"#) == .string("&lt;b&gt;Tom &amp; &quot;Jerry&quot;&lt;/b&gt; &#39;x&#39;"))
        #expect(evaluate("escapeHTML(missing)") == .null)
        #expect(evaluate(#"html("<b>" + escapeHTML("1 < 2") + "</b>").toString()"#) == .string("1 < 2"))
    }
}
