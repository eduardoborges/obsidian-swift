import Testing
@testable import VaultKit

@Suite struct SearchQueryTests {
    private func word(_ text: String, _ field: SearchTerm.Field = .nameOrContent, matchesCase: Bool = false) -> SearchQuery {
        .term(SearchTerm(.text(text), field: field, matchesCase: matchesCase))
    }

    private func parse(_ text: String) -> SearchQuery {
        SearchQuery(parsing: text)
    }

    @Test func wordsMustAllMatch() {
        #expect(parse("meeting") == word("meeting"))
        #expect(parse("  meeting   work ") == .and([word("meeting"), word("work")]))
        #expect(parse("") == .and([]))
    }

    @Test func quotesMakeAPhrase() {
        #expect(parse("\"star wars\" movie") == .and([word("star wars"), word("movie")]))
        #expect(parse(#""they said \"hello\" to each other""#) == word("they said \"hello\" to each other"))
    }

    @Test func orBindsLessTightlyThanWordsSideBySide() {
        #expect(parse("meeting OR work") == .or([word("meeting"), word("work")]))
        #expect(parse("meeting work OR meetup personal") == .or([
            .and([word("meeting"), word("work")]),
            .and([word("meetup"), word("personal")]),
        ]))
        // Only the capitalized word is the operator.
        #expect(parse("meeting or work") == .and([word("meeting"), word("or"), word("work")]))
        #expect(parse("ORACLE") == word("ORACLE"))
    }

    @Test func parenthesesGroup() {
        #expect(parse("meeting (work OR meetup) personal") == .and([
            word("meeting"), .or([word("work"), word("meetup")]), word("personal"),
        ]))
    }

    @Test func aHyphenExcludes() {
        #expect(parse("meeting -work") == .and([word("meeting"), .not(word("work"))]))
        #expect(parse("meeting -work -meetup") == .and([word("meeting"), .not(word("work")), .not(word("meetup"))]))
        #expect(parse("meeting -(work meetup)") == .and([word("meeting"), .not(.and([word("work"), word("meetup")]))]))
        #expect(parse("well-known") == word("well-known"))
    }

    @Test func fieldOperatorsApplyToTheirOperand() {
        #expect(parse("file:.jpg") == word(".jpg", .fileName))
        #expect(parse("path:\"Daily notes/2022-07\"") == word("Daily notes/2022-07", .path))
        #expect(parse("content:\"happy cat\"") == word("happy cat", .content))
        #expect(parse("file:(draft OR final) report") == .and([
            .or([word("draft", .fileName), word("final", .fileName)]), word("report"),
        ]))
    }

    @Test func caseOperators() {
        #expect(parse("match-case:HappyCat") == word("HappyCat", matchesCase: true))
        #expect(parse("ignore-case:ikea") == word("ikea"))
        #expect(parse("match-case:(Foo ignore-case:bar)") == .and([word("Foo", matchesCase: true), word("bar")]))
        #expect(parse("file:match-case:Draft") == word("Draft", .fileName, matchesCase: true))
    }

    @Test func tags() {
        #expect(parse("tag:#work") == .tag("work"))
        #expect(parse("tag:work") == .tag("work"))
        #expect(parse("tag:(#a OR #b)") == .or([.tag("a"), .tag("b")]))
        #expect(parse("-tag:#done") == .not(.tag("done")))
    }

    @Test func unitOperatorsTakeAQuery() {
        #expect(parse("line:(mix flour)") == .within(.line, .and([word("mix"), word("flour")])))
        #expect(parse("block:(dog cat)") == .within(.block, .and([word("dog"), word("cat")])))
        #expect(parse("section:(dog cat)") == .within(.section, .and([word("dog"), word("cat")])))
        #expect(parse("task:call") == .within(.task, word("call")))
        #expect(parse("task-todo:call") == .within(.openTask, word("call")))
        #expect(parse("task-done:(call OR email)") == .within(.doneTask, .or([word("call"), word("email")])))
        #expect(parse("-line:(mix flour)") == .not(.within(.line, .and([word("mix"), word("flour")]))))
    }

    @Test func properties() {
        #expect(parse("[aliases]") == .property("aliases", value: nil))
        #expect(parse("[aliases:Name]") == .property("aliases", value: word("Name")))
        #expect(parse("[status:Draft OR Published]") == .property("status", value: .or([word("Draft"), word("Published")])))
        #expect(parse("[status:\"in progress\"]") == .property("status", value: word("in progress")))
        #expect(parse("[aliases:null]") == .property("aliases", value: .emptyValue))
        #expect(parse("meeting [duration:<5]") == .and([word("meeting"), .property("duration", value: .compare(.lessThan, "5"))]))
        #expect(parse("[duration:>5]") == .property("duration", value: .compare(.greaterThan, "5")))
        #expect(parse("[time:10:30]") == .property("time", value: word("10:30")))
    }

    @Test func slashesMakeARegularExpression() {
        let date = #"\d{4}-\d{2}-\d{2}"#
        #expect(parse("/\(date)/") == .term(SearchTerm(.regex(date))))
        #expect(parse("path:/\(date)/") == .term(SearchTerm(.regex(date), field: .path)))
        #expect(parse("line:(/^- \\[ \\]/ call)") == .within(.line, .and([.term(SearchTerm(.regex(#"^- \[ \]"#))), word("call")])))
        #expect(parse(#"/a\/b/"#) == .term(SearchTerm(.regex(#"a\/b"#))))
        // Not closed, or closed in the middle of a word: plain text.
        #expect(parse("/usr/local") == word("/usr/local"))
        #expect(parse("and/or") == word("and/or"))
    }

    @Test func aWordWithAColonThatIsNoOperatorIsText() {
        #expect(parse("note:draft") == word("note:draft"))
        #expect(parse("https://obsidian.md") == word("https://obsidian.md"))
    }

    /// The search runs on every keystroke, so each step of typing a query has to parse.
    @Test func halfTypedQueriesParse() {
        #expect(parse("\"star wa") == word("star wa"))
        #expect(parse("(work OR") == word("work"))
        #expect(parse("meeting OR") == word("meeting"))
        #expect(parse("OR") == .and([]))
        #expect(parse("-") == .and([]))
        #expect(parse("meeting -") == word("meeting"))
        #expect(parse("tag:") == .and([]))
        #expect(parse("meeting -tag:") == word("meeting"))
        #expect(parse("meeting file:") == word("meeting"))
        #expect(parse("task-todo:") == .within(.openTask, .and([])))
        #expect(parse("/ab(") == word("/ab"))
        #expect(parse("[status:") == .property("status", value: nil))
        #expect(parse("[sta") == .property("sta", value: nil))
        #expect(parse("[") == .and([]))
        #expect(parse("()") == .and([]))
        #expect(parse("a ) b") == .and([word("a"), word("b")]))
        #expect(parse("\"\"") == .and([]))
        #expect(parse("line:(") == .and([]))
        #expect(parse("meeting -line:") == word("meeting"))
        #expect(parse("meeting section:(-") == word("meeting"))
        #expect(parse("tag:#") == .and([]))
        #expect(parse("meeting -tag:#") == word("meeting"))
    }

    @Test func aQueryWithNothingToSearchForIsEmpty() {
        for text in ["", " ", "tag:", "tag:#", "tag:(#", "file:", "\"", "(", "[", "-", "OR", "-tag:", "-tag:#",
                     "line:", "line:(", "line:(-", "-line:", "block:(", "section:", "section:()"] {
            #expect(parse(text).isEmpty, "\(text)")
        }
        #expect(!parse("task-todo:").isEmpty)
        #expect(!parse("task:(").isEmpty)
        #expect(!parse("a").isEmpty)
    }

    @Test func monotoneQueriesHaveNoExclusions() {
        #expect(parse("a (b OR c) tag:x [p:v]").isMonotone)
        #expect(!parse("a -b").isMonotone)
        #expect(!parse("line:(a -b)").isMonotone)
    }
}
