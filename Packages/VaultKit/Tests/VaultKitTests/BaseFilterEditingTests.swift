import Foundation
import Testing
@testable import VaultKit

/// The Filter popover: conditions read as property, operator and value, and each change written line by line.
@Suite struct BaseFilterEditingTests {
    // MARK: Conditions

    @Test(arguments: [
        ("status == \"todo\"", "status", BaseFilterCondition.Operator.equals, BaseFilterCondition.Value.text("todo")),
        ("status != \"pago\"", "status", .notEquals, .text("pago")),
        ("note.status == \"x\"", "status", .equals, .text("x")),
        ("paginas > 300", "paginas", .greaterThan, .number(300)),
        ("nota >= -1.5", "nota", .greaterThanOrEqual, .number(-1.5)),
        ("lido == true", "lido", .equals, .boolean(true)),
        ("prazo < date(\"2026-01-01\")", "prazo", .lessThan, .date("2026-01-01")),
        ("autor.contains(\"Herbert\")", "autor", .contains, .text("Herbert")),
        ("!autor.contains(\"Herbert\")", "autor", .notContains, .text("Herbert")),
        ("titulo.startsWith(\"O \")", "titulo", .startsWith, .text("O ")),
        ("titulo.endsWith(\"s\")", "titulo", .endsWith, .text("s")),
        ("file.inFolder(\"🏠 Pessoal/Leituras\")", "file.folder", .inFolder, .text("🏠 Pessoal/Leituras")),
        ("file.hasTag(\"livro\")", "file.tags", .hasTag, .text("livro")),
        ("file.hasLink(\"Duna\")", "file.links", .hasLink, .text("Duna")),
        ("formula.total <= 10", "formula.total", .lessThanOrEqual, .number(10)),
        ("file.name == \"Duna\"", "file.name", .equals, .text("Duna")),
        ("note[\"data de entrega\"] < date(\"2026-01-01\")", "data de entrega", .lessThan, .date("2026-01-01")),
        ("obs == \"diz \\\"oi\\\"\"", "obs", .equals, .text("diz \"oi\"")),
    ])
    func readsAConditionThatPrintsBackTheSame(expression: String, property: String, op: BaseFilterCondition.Operator, value: BaseFilterCondition.Value) throws {
        let condition = try #require(BaseFilterCondition(parsing: expression))
        #expect(condition.property == property)
        #expect(condition.op == op)
        #expect(condition.value == value)
        #expect(condition.expression == expression)
    }

    @Test func readsEmptyChecks() throws {
        let empty = try #require(BaseFilterCondition(parsing: "tags.isEmpty()"))
        #expect(empty.op == .isEmpty && empty.value == nil)
        #expect(BaseFilterCondition(parsing: "!tags.isEmpty()")?.op == .isNotEmpty)
    }

    /// Anything the fields wouldn't write back exactly stays a raw expression.
    @Test(arguments: [
        "status==\"x\"", "status == 'x'", "a && b", "file.mtime > now() - \"1 week\"", "price * 2 > 10", "!lido",
        "status == other", "file.inFolder(this.file.folder)", "tags.contains(\"a\", \"b\")", "file == this", "", "(",
    ])
    func leavesOtherExpressionsAlone(_ expression: String) {
        #expect(BaseFilterCondition(parsing: expression) == nil)
    }

    @Test func writesTheShortestPropertyName() {
        #expect(BaseFilterCondition(property: "status", op: .equals, value: .text("a")).expression == "status == \"a\"")
        #expect(BaseFilterCondition(property: "data de entrega", op: .isEmpty, value: nil).expression == "note[\"data de entrega\"].isEmpty()")
        #expect(BaseFilterCondition(property: "file", op: .equals, value: .number(1)).expression == "note[\"file\"] == 1")
        #expect(BaseFilterCondition(property: "competência", op: .equals, value: .text("2026-01")).expression == "competência == \"2026-01\"")
        #expect(BaseFilterCondition(property: "formula.Type icon", op: .isNotEmpty, value: nil).expression == "!formula[\"Type icon\"].isEmpty()")
        #expect(BaseFilterCondition(property: "file.folder", op: .inFolder, value: .text("A")).expression == "file.inFolder(\"A\")")
        // A changed property drops the way the old one was written.
        var condition = try! #require(BaseFilterCondition(parsing: "note.status == \"x\""))
        condition.property = "fase"
        #expect(condition.expression == "fase == \"x\"")
    }

    @Test func readsTypedValues() {
        #expect(BaseFilterCondition.Value(typed: " 12.5 ", for: .number) == .number(12.5))
        #expect(BaseFilterCondition.Value(typed: "True", for: .checkbox) == .boolean(true))
        #expect(BaseFilterCondition.Value(typed: "false", for: .checkbox) == .boolean(false))
        #expect(BaseFilterCondition.Value(typed: "2026-03-01", for: .date) == .date("2026-03-01"))
        #expect(BaseFilterCondition.Value(typed: " a ", for: .text) == .text(" a "))
    }

    /// Text that doesn't read as the type isn't turned into some other value. `lido != true` retyped as "yes" would
    /// otherwise save `lido != false`, the opposite filter.
    @Test func refusesTypedValuesThatDontFitTheType() {
        #expect(BaseFilterCondition.Value(typed: "yes", for: .checkbox) == nil)
        #expect(BaseFilterCondition.Value(typed: "", for: .checkbox) == nil)
        #expect(BaseFilterCondition.Value(typed: "doze", for: .number) == nil)
        #expect(BaseFilterCondition.Value(typed: "12/03/2026", for: .date) == nil)
    }

    @Test func findsAnItemByItsPath() {
        let filters = BaseFilterItem.group(.and, [.condition("a"), .group(.or, [.condition("b")])])
        #expect(filters.item(at: [1, 0]) == .condition("b"))
        #expect(filters.item(at: [2]) == nil)
        #expect(BaseFilterItem.condition("a").item(at: [0]) == .condition("a"))
        #expect(BaseFilterItem.condition("a").item(at: [1]) == nil)
    }

    /// A condition moved to a property of another type gets a value of that type, not `lido == ""`.
    @Test func convertsAValueToAnotherType() {
        typealias Value = BaseFilterCondition.Value
        #expect(Value.text("").converted(to: .checkbox) == .boolean(true))
        #expect(Value.text("false").converted(to: .checkbox) == .boolean(false))
        #expect(Value.text("12").converted(to: .number) == .number(12))
        #expect(Value.text("doze").converted(to: .number) == .number(0))
        #expect(Value.text("2026-03-01").converted(to: .date) == .date("2026-03-01"))
        if case .date = Value.text("").converted(to: .dateTime) {} else { Issue.record("not a date") }
        #expect(Value.number(3).converted(to: .text) == .text("3"))
        #expect(Value.boolean(true).converted(to: .checkbox) == .boolean(true))
        #expect(Value.date("2026-03-01").date != nil)
    }

    @Test func offersOperatorsByType() {
        #expect(BaseFilterCondition.Operator.choices(for: "paginas", type: .number).contains(.greaterThan))
        #expect(!BaseFilterCondition.Operator.choices(for: "autor", type: .text).contains(.greaterThan))
        #expect(BaseFilterCondition.Operator.choices(for: "tags", type: .tags) == [.contains, .notContains, .isEmpty, .isNotEmpty])
        #expect(BaseFilterCondition.Operator.choices(for: "file.folder", type: nil).first == .inFolder)
        #expect(BaseFilterCondition.Operator.choices(for: "lido", type: .checkbox) == [.equals, .notEquals])
    }

    // MARK: Reading the tree

    /// Laid out like the nested example in Obsidian's help, with each list at its key's column.
    let source = """
        filters:
          or:
            - file.hasTag("tag")
            - and:
              - file.hasTag("book")
              - file.hasLink("Textbook")
              - not:
                - file.hasTag("book")
                - file.inFolder("Required Reading")
        views:
          - type: table
            name: Livros # só os de papel
            filters: 'formato == "papel"'
          - type: table
            name: Todos

        """

    @Test func readsTheFiltersOfEachScope() throws {
        #expect(try BaseFilterItem.filters(in: source, scope: .allViews) == .group(.or, [
            .condition("file.hasTag(\"tag\")"),
            .group(.and, [
                .condition("file.hasTag(\"book\")"),
                .condition("file.hasLink(\"Textbook\")"),
                .group(.not, [.condition("file.hasTag(\"book\")"), .condition("file.inFolder(\"Required Reading\")")]),
            ]),
        ]))
        #expect(try BaseFilterItem.filters(in: source, scope: .view(0)) == .condition("formato == \"papel\""))
        #expect(try BaseFilterItem.filters(in: source, scope: .view(1)) == nil)
        #expect(try BaseFilterItem.filters(in: "filters:\n  and:\n    - 3\n    - {a: b}\n", scope: .allViews)
            == .group(.and, [.unreadable("3"), .unreadable("{\"a\": \"b\"}")]))
    }

    // MARK: Writing

    func replacing(_ old: String, with new: String, in text: String? = nil) -> String {
        let text = text ?? source
        #expect(text.components(separatedBy: old).count == 2, "\(old) isn't there once")
        return text.replacingOccurrences(of: old, with: new)
    }

    @Test func startsAnAllGroup() throws {
        let added = try BaseFileWriter.addingFilter("status == \"todo\"", toGroup: [], scope: .view(1), of: source)
        #expect(added == source + "    filters:\n      and:\n        - status == \"todo\"\n")
        #expect(try BaseFile.parse(added).views[1].filters == .and([.expression("status == \"todo\"")]))
    }

    @Test func addsConditionsAndGroups() throws {
        #expect(try BaseFileWriter.addingFilter("lido == true", toGroup: [], scope: .allViews, of: source)
            == replacing("        - file.inFolder(\"Required Reading\")\n", with: "        - file.inFolder(\"Required Reading\")\n    - lido == true\n"))
        #expect(try BaseFileWriter.addingFilter("file.inFolder(\"X\")", toGroup: [1], scope: .allViews, of: source)
            == replacing("        - file.inFolder(\"Required Reading\")\n", with: "        - file.inFolder(\"Required Reading\")\n      - file.inFolder(\"X\")\n"))
        let group = try BaseFileWriter.addingFilterGroup(toGroup: [], scope: .allViews, of: source)
        #expect(group == replacing("        - file.inFolder(\"Required Reading\")\n", with: "        - file.inFolder(\"Required Reading\")\n    - and: []\n"))
        let inGroup = try BaseFileWriter.addingFilter("a == 1", toGroup: [2], scope: .allViews, of: group)
        #expect(inGroup == replacing("    - and: []\n", with: "    - and:\n        - a == 1\n", in: group))
    }

    /// Text that YAML would read another way goes in quotes.
    @Test func quotesConditionsWhereYAMLNeedsIt() throws {
        let added = try BaseFileWriter.addingFilter("status == \"a: b\"", toGroup: [], scope: .allViews, of: source)
        #expect(added.contains("    - 'status == \"a: b\"'\n"))
        guard case .group(_, let items)? = try BaseFilterItem.filters(in: added, scope: .allViews) else {
            Issue.record("The filters aren't a group")
            return
        }
        #expect(items.last == .condition("status == \"a: b\""))
    }

    /// A single condition written as text becomes the first of an All group.
    @Test func turnsASingleConditionIntoAGroup() throws {
        let added = try BaseFileWriter.addingFilter("lido == true", toGroup: [], scope: .view(0), of: source)
        #expect(added == replacing(
            "    filters: 'formato == \"papel\"'\n",
            with: "    filters:\n      and:\n        - formato == \"papel\"\n        - lido == true\n"
        ))
        let any = try BaseFileWriter.settingConjunction(.or, ofGroup: [], scope: .view(0), of: source)
        #expect(any == replacing("    filters: 'formato == \"papel\"'\n", with: "    filters:\n      or:\n        - formato == \"papel\"\n"))
    }

    @Test func changesAConditionInPlace() throws {
        #expect(try BaseFileWriter.settingFilter("file.hasLink(\"Livro\")", at: [1, 1], scope: .allViews, of: source)
            == replacing("      - file.hasLink(\"Textbook\")", with: "      - file.hasLink(\"Livro\")"))
        #expect(try BaseFileWriter.settingFilter("formato != \"papel\"", at: [0], scope: .view(0), of: source)
            == replacing("filters: 'formato == \"papel\"'", with: "filters: 'formato != \"papel\"'"))
    }

    @Test func removesConditionsAndGroups() throws {
        #expect(try BaseFileWriter.removingFilter(at: [1, 2, 0], scope: .allViews, of: source)
            == replacing("        - file.hasTag(\"book\")\n        - file.inFolder", with: "        - file.inFolder"))
        #expect(try BaseFileWriter.removingFilter(at: [1, 2], scope: .allViews, of: source)
            == replacing("      - not:\n        - file.hasTag(\"book\")\n        - file.inFolder(\"Required Reading\")\n", with: ""))
        #expect(try BaseFileWriter.removingFilter(at: [0], scope: .view(0), of: source)
            == replacing("    filters: 'formato == \"papel\"'\n", with: ""))

        // The last condition takes the whole filter along.
        let one = "filters:\n  and:\n    - a == 1 # só esse\nviews:\n  - type: table\n"
        #expect(try BaseFileWriter.removingFilter(at: [0], scope: .allViews, of: one) == "views:\n  - type: table\n")
        // An inner group left empty stays, as an empty group.
        let nested = "filters:\n  and:\n    - x == 1\n    - or:\n        - a == 1\n"
        #expect(try BaseFileWriter.removingFilter(at: [1, 0], scope: .allViews, of: nested) == "filters:\n  and:\n    - x == 1\n    - or: []\n")
        // Filters in a shape the popover can't read go as a whole.
        for unreadable in ["filters: {}\n", "filters: []\n", "filters:\n  and: [a]\n  or: [b]\n"] {
            #expect(try BaseFileWriter.removingFilter(at: [0], scope: .allViews, of: unreadable + "views: []\n") == "views: []\n")
        }
    }

    @Test func changesAGroupsConjunction() throws {
        #expect(try BaseFileWriter.settingConjunction(.and, ofGroup: [], scope: .allViews, of: source)
            == replacing("  or:\n    - file.hasTag(\"tag\")", with: "  and:\n    - file.hasTag(\"tag\")"))
        let none = try BaseFileWriter.settingConjunction(.or, ofGroup: [1, 2], scope: .allViews, of: source)
        #expect(none == replacing("      - not:\n", with: "      - or:\n"))
        #expect(try BaseFileWriter.settingConjunction(.not, ofGroup: [1, 2], scope: .allViews, of: source) == source)
    }

    @Test func refusesPlacesThatArentThere() {
        #expect(throws: BaseError.self) { try BaseFileWriter.addingFilter("a", toGroup: [0], scope: .allViews, of: source) }
        #expect(throws: BaseError.self) { try BaseFileWriter.settingFilter("a", at: [7], scope: .allViews, of: source) }
        #expect(throws: BaseError.self) { try BaseFileWriter.addingFilter("a", toGroup: [], scope: .view(5), of: source) }
    }

    @Test func writesEachChangeLineByLine() throws {
        _ = try edited(source) { root throws(BaseError) in SetChange(["filters", "or", 1, "and", 0], to: .text("a == 1"), in: root) }
        _ = try edited(source) { _ throws(BaseError) in try RenameKeyChange(["filters", "or", 1, "and", 2, "not"], to: "and") }
        _ = try edited(source) { _ throws(BaseError) in RemoveItemChange(path: ["filters", "or", 1, "and"], index: 0, whenEmpty: .keepEmptyList) }
    }
}
