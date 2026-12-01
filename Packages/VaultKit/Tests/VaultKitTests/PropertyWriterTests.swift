import Foundation
import Testing
import Yams
@testable import VaultKit

/// Reads a note's properties the way bases do.
private func properties(_ note: String) throws -> [String: BaseValue] {
    BaseRecord.properties(in: note).values
}

/// Sets `key` and checks what matters for compatibility: the key reads back as `value`, every other
/// property reads back unchanged, and the body is byte for byte the same.
@discardableResult
private func set(_ key: String, to value: BaseValue, in note: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    let edited = PropertyWriter.setting(key, to: value, in: note)
    var expected = try properties(note)
    expected[key] = value
    #expect(try properties(edited) == expected, sourceLocation: sourceLocation)
    #expect(Frontmatter.body(of: edited) == Frontmatter.body(of: note), sourceLocation: sourceLocation)
    return edited
}

@Suite struct PropertyWriterTests {
    let note = "---\ntitle: Duna\npaginas: 412\nlido: false\n---\n# Duna\n"

    @Test func replacesOnlyThatLine() throws {
        #expect(try set("paginas", to: .number(500), in: note) == "---\ntitle: Duna\npaginas: 500\nlido: false\n---\n# Duna\n")
        #expect(try set("lido", to: .bool(true), in: note) == "---\ntitle: Duna\npaginas: 412\nlido: true\n---\n# Duna\n")
    }

    @Test func clearingKeepsTheKey() throws {
        #expect(try set("paginas", to: .null, in: note) == "---\ntitle: Duna\npaginas:\nlido: false\n---\n# Duna\n")
    }

    @Test func addsAMissingKeyLast() throws {
        #expect(try set("nota", to: .number(4.5), in: note) == "---\ntitle: Duna\npaginas: 412\nlido: false\nnota: 4.5\n---\n# Duna\n")
        #expect(try set("nota", to: .number(5), in: "---\n---\nTexto") == "---\nnota: 5\n---\nTexto")
    }

    @Test func createsFrontmatterWhenThereIsNone() throws {
        #expect(try set("lido", to: .bool(true), in: "# Nota\nTexto\n") == "---\nlido: true\n---\n# Nota\nTexto\n")
    }

    @Test func replacesBlockListsAtEitherIndent() throws {
        let indented = "---\ntags:\n  - a\n  - b\nautor: X\n---\n"
        #expect(try set("tags", to: .list([.string("c")]), in: indented) == "---\ntags:\n  - c\nautor: X\n---\n")
        #expect(try set("tags", to: .string("c"), in: indented) == "---\ntags: c\nautor: X\n---\n")

        let flush = "---\ntags:\n- a\n- b\nautor: X\n---\n"
        #expect(try set("tags", to: .list([.string("c"), .string("d")]), in: flush) == "---\ntags:\n  - c\n  - d\nautor: X\n---\n")
    }

    @Test func replacesFlowListsAndMultilineStrings() throws {
        #expect(try set("autor", to: .string("C"), in: "---\nautor: [A, B]\nano: 1965\n---\n") == "---\nautor: C\nano: 1965\n---\n")
        #expect(try set("autor", to: .list([.string("A")]), in: "---\nautor: B\n---\n") == "---\nautor:\n  - A\n---\n")
        #expect(try set("resumo", to: .string("curto"), in: "---\nresumo: |\n  linha 1\n\n  linha 2\nautor: X\n---\n") == "---\nresumo: curto\nautor: X\n---\n")
    }

    @Test func keepsCommentsQuotedKeysAndNestedKeys() throws {
        #expect(try set("nota", to: .number(5), in: "---\nnota: 4 # de 5\n---\n") == "---\nnota: 5 # de 5\n---\n")
        #expect(try set("nota", to: .null, in: "---\nnota: \"a # b\" # fim\n---\n") == "---\nnota: # fim\n---\n")
        #expect(try set("data de início", to: .date(BaseDates.parse("2026-12-01")!), in: "---\n\"data de início\": 2026-11-01\n---\n")
            == "---\n\"data de início\": 2026-12-01\n---\n")
        // Only the top-level key changes, not one nested under another property.
        #expect(try set("paginas", to: .number(3), in: "---\nmeta:\n  paginas: 1\npaginas: 2\n---\n") == "---\nmeta:\n  paginas: 1\npaginas: 3\n---\n")
        #expect(try set("a:b", to: .number(2), in: "---\na:b: 1\n---\n") == "---\na:b: 2\n---\n")
    }

    @Test func keepsWindowsLineBreaks() throws {
        let crlf = "---\r\ntitle: A\r\nn: 1\r\n---\r\nbody\r\n"
        #expect(try set("n", to: .number(2), in: crlf) == "---\r\ntitle: A\r\nn: 2\r\n---\r\nbody\r\n")
        #expect(try set("tags", to: .list([.string("x")]), in: crlf) == "---\r\ntitle: A\r\nn: 1\r\ntags:\r\n  - x\r\n---\r\nbody\r\n")
    }

    @Test func quotesTextThatYAMLWouldReadAsSomethingElse() throws {
        let tricky = [
            "true", "No", "null", "~", "450", "-3", "4.5", ".5", "1_000", "0x1F", "2026-11-29", "10:30", ".inf",
            "a: b", "a #b", "#tag", "- item", "[[Duna]]", "{x}", "?q", "!bang", "|pipe", ">gt", "*star", "&amp",
            "'single", "\"double", "%pct", "@at", "`tick", " lead", "trail ", "", "multi\nline", "tab\there",
            "back\\slash", "fim:", "C#", "say \"hi\"", "ação", "Tolkien, J.R.R.", "3 kg", "2026 planos",
        ]
        for text in tricky {
            let edited = PropertyWriter.setting("k", to: .string(text), in: "---\n---\n")
            let loaded = try Yams.load(yaml: String(edited[Frontmatter.find(in: edited)!.yamlRange])) as? [String: Any]
            #expect(loaded?["k"] as? String == text, "\(text) was written as \(edited)")
        }
        // Plain where it's safe, so the file looks like one Obsidian wrote.
        #expect(PropertyWriter.setting("k", to: .string("Frank Herbert"), in: "") == "---\nk: Frank Herbert\n---\n")
        #expect(PropertyWriter.setting("k", to: .string("3 kg"), in: "") == "---\nk: 3 kg\n---\n")
        // Yams reads `+.5` as text, but Obsidian reads YAML 1.2, where it's a number.
        #expect(PropertyWriter.setting("k", to: .string("+.5"), in: "") == "---\nk: \"+.5\"\n---\n")
    }

    @Test func writesNumbersDatesAndLinksTheWayObsidianDoes() throws {
        #expect(YAMLText.scalar(.number(450)) == "450")
        #expect(YAMLText.scalar(.number(-3)) == "-3")
        #expect(YAMLText.scalar(.number(0.1)) == "0.1")
        #expect(YAMLText.scalar(.number(0.00001)) == "0.00001")
        #expect(YAMLText.scalar(.date(BaseDates.parse("2026-11-29")!)) == "2026-11-29")
        #expect(YAMLText.scalar(.date(BaseDates.parse("2026-11-29 10:30")!)) == "2026-11-29T10:30:00")
        #expect(YAMLText.scalar(.link("Duna")) == "\"[[Duna]]\"")

        try set("inicio", to: .date(BaseDates.parse("2026-11-29 10:30")!), in: note)
        try set("serie", to: .link("Duna"), in: note)
        try set("relacionados", to: .list([.link("Duna"), .string("livro solto")]), in: note)
    }

    @Test func keepsTheZoneADateAndTimeWasWrittenIn() throws {
        try inZone("America/Sao_Paulo") { () throws in
            let picked = instant("2026-09-03 11:30", in: "America/Sao_Paulo")
            let utc = PropertyWriter.setting("utc", to: .date(picked), in: "---\nutc: 2026-09-02T14:30:00Z # UTC\n---\n")
            #expect(utc == "---\nutc: 2026-09-03T14:30:00Z # UTC\n---\n")
            #expect(try properties(utc)["utc"] == .date(picked))
            #expect(PropertyWriter.setting("t", to: .date(picked), in: "---\nt: 2026-09-02T14:30:00+05:30\n---\n")
                == "---\nt: 2026-09-03T20:00:00+05:30\n---\n")
            #expect(PropertyWriter.setting("t", to: .date(picked), in: "---\nt: \"2026-09-02T14:30:00Z\"\n---\n")
                == "---\nt: 2026-09-03T14:30:00Z\n---\n")
            // In a date and time property, local midnight is a time and keeps the zone. Anywhere else it's a day.
            let midnight = instant("2026-09-03", in: "America/Sao_Paulo")
            #expect(PropertyWriter.setting("utc", to: .date(midnight), in: "---\nutc: 2026-09-02T14:30:00Z\n---\n", as: .dateTime)
                == "---\nutc: 2026-09-03T03:00:00Z\n---\n")
            #expect(PropertyWriter.setting("utc", to: .date(midnight), in: "---\nutc: 2026-09-02T14:30:00Z\n---\n", as: .date)
                == "---\nutc: 2026-09-03\n---\n")
            // Without a zone, dates are written in local time.
            #expect(PropertyWriter.setting("t", to: .date(picked), in: "---\nt: 2026-09-02T14:30:00\n---\n") == "---\nt: 2026-09-03T11:30:00\n---\n")
            #expect(PropertyWriter.setting("d", to: .date(midnight), in: "---\nd: 2026-09-02\n---\n") == "---\nd: 2026-09-03\n---\n")
        }
        inZone("UTC") {
            let picked = instant("2026-09-03 14:30", in: "UTC")
            #expect(PropertyWriter.setting("t", to: .date(picked), in: "---\nt: 2026-09-02T11:30:00-03:00\n---\n")
                == "---\nt: 2026-09-03T11:30:00-03:00\n---\n")
        }
    }

    @Test func writesADayPickedOverADateAndTimeAsADay() {
        inZone("Asia/Tokyo") {
            let day = instant("2026-09-05", in: "Asia/Tokyo")
            let note = "---\ndue: 2026-09-02T14:30:00Z\n---\n"
            #expect(PropertyWriter.setting("due", to: .date(day), in: note) == "---\ndue: 2026-09-05\n---\n")
            #expect(PropertyWriter.setting("due", to: .date(day), in: note, as: .date) == "---\ndue: 2026-09-05\n---\n")
            #expect(PropertyWriter.setting("due", to: .date(day), in: note, as: .dateTime) == "---\ndue: 2026-09-04T15:00:00Z\n---\n")
            // A time typed in a date column keeps the zone.
            let time = instant("2026-09-05 10:00", in: "Asia/Tokyo")
            #expect(PropertyWriter.setting("due", to: .date(time), in: note, as: .date) == "---\ndue: 2026-09-05T01:00:00Z\n---\n")
        }
    }
}

/// The edits the properties panel makes, one property at a time.
@Suite struct PropertyPanelWriterTests {
    let note = "---\ntitle: Duna\ntags:\n  - ficcao\n  - classico\nlido: false # ainda não\n---\n# Duna\n"

    @Test func writesEachTypeAsObsidianDoes() throws {
        let edited = [
            PropertyWriter.setting("title", to: .string("Duna Messias"), in: note),
            PropertyWriter.setting("tags", to: .list([.string("ficcao")]), in: note),
            PropertyWriter.setting("lido", to: .bool(true), in: note),
            PropertyWriter.setting("paginas", to: try PropertyType.number.value(from: "412"), in: note),
            PropertyWriter.setting("inicio", to: PropertyType.date.value(for: BaseDates.parse("2026-11-30 15:20")!), in: note),
            PropertyWriter.setting("hora", to: PropertyType.dateTime.value(for: BaseDates.parse("2026-11-30 14:30")!), in: note),
            PropertyWriter.setting("meia", to: PropertyType.dateTime.value(for: BaseDates.parse("2026-11-30")!), in: note),
            PropertyWriter.setting("serie", to: .string("[[Duna]]"), in: note),
        ]
        let head = "---\ntitle: Duna\ntags:\n  - ficcao\n  - classico\nlido: false # ainda não\n"
        #expect(edited == [
            "---\ntitle: Duna Messias\ntags:\n  - ficcao\n  - classico\nlido: false # ainda não\n---\n# Duna\n",
            "---\ntitle: Duna\ntags:\n  - ficcao\nlido: false # ainda não\n---\n# Duna\n",
            "---\ntitle: Duna\ntags:\n  - ficcao\n  - classico\nlido: true # ainda não\n---\n# Duna\n",
            head + "paginas: 412\n---\n# Duna\n",
            head + "inicio: 2026-11-30\n---\n# Duna\n",
            head + "hora: 2026-11-30T14:30:00\n---\n# Duna\n",
            head + "meia: 2026-11-30T00:00:00\n---\n# Duna\n",
            head + "serie: \"[[Duna]]\"\n---\n# Duna\n",
        ])
        // A date and time at midnight still reads as one with a time.
        let midnight = NoteProperties.read(edited[6])["meia"]!
        #expect(PropertyField(midnight, type: .dateTime) == .dateTime(BaseDates.parse("2026-11-30")!))
    }

    @Test func removesAPropertyWithItsLines() {
        #expect(PropertyWriter.removing("tags", in: note) == "---\ntitle: Duna\nlido: false # ainda não\n---\n# Duna\n")
        #expect(PropertyWriter.removing("lido", in: note) == "---\ntitle: Duna\ntags:\n  - ficcao\n  - classico\n---\n# Duna\n")
        #expect(PropertyWriter.removing("outra", in: note) == note)
        // The fences stay around nothing, and a comment stays where it was.
        #expect(PropertyWriter.removing("a", in: "---\na: 1\n---\nTexto") == "---\n---\nTexto")
        #expect(PropertyWriter.removing("a", in: "---\n# fonte: livro\na: 1\nb: 2\n---\n") == "---\n# fonte: livro\nb: 2\n---\n")
        #expect(PropertyWriter.removing("n", in: "---\r\nn: 1\r\nm: 2\r\n---\r\n") == "---\r\nm: 2\r\n---\r\n")
        // A comment between a key and its items is part of the value, so no item is left behind.
        let commented = "---\ntags:\n# my tags\n- a\n- b\n# about the title\ntitle: T\n---\n"
        #expect(PropertyWriter.removing("tags", in: commented) == "---\n# about the title\ntitle: T\n---\n")
        #expect(PropertyWriter.setting("tags", to: .list([.string("x")]), in: commented) == "---\ntags:\n  - x\n# about the title\ntitle: T\n---\n")
    }

    /// A pill's x and the add field change one item. The others stay as written, with their quotes and comments,
    /// even ones YAML 1.1 and 1.2 read differently.
    @Test func removesOneListItemAndLeavesTheOthersAsWritten() {
        let list = "---\nitems:\n  - yes\n  - on\n  - 10:30\n  - 0755\n  - 1_000\n  - 19.99\n  - ~\n  - drop\nfim: 1\n---\nTexto"
        #expect(PropertyWriter.applying(.removeItem("items", at: 7), to: list)
            == "---\nitems:\n  - yes\n  - on\n  - 10:30\n  - 0755\n  - 1_000\n  - 19.99\n  - ~\nfim: 1\n---\nTexto")
        #expect(PropertyWriter.applying(.removeItem("links", at: 1), to: "---\nlinks:\n  - \"[[A]]\" # first\n  - \"[[B]]\"\n---\n")
            == "---\nlinks:\n  - \"[[A]]\" # first\n---\n")
        #expect(PropertyWriter.applying(.removeItem("p", at: 1), to: "---\np: [\"[[A]]\", '[[B]]', yes]\n---\n")
            == "---\np: [\"[[A]]\", yes]\n---\n")
        // The last item out leaves the property empty, and a single value counts as one item.
        #expect(PropertyWriter.applying(.removeItem("tags", at: 0), to: "---\ntags:\n  - a\nb: 1\n---\n") == "---\ntags:\nb: 1\n---\n")
        #expect(PropertyWriter.applying(.removeItem("tags", at: 0), to: "---\ntags: a # só um\n---\n") == "---\ntags: # só um\n---\n")
        #expect(PropertyWriter.applying(.removeItem("tags", at: 3), to: "---\ntags: [a]\n---\n") == "---\ntags: [a]\n---\n")
        #expect(PropertyWriter.applying(.removeItem("x", at: 0), to: "---\ntags: [a]\n---\n") == "---\ntags: [a]\n---\n")
    }

    @Test func addsOneListItemAndLeavesTheOthersAsWritten() {
        #expect(PropertyWriter.applying(.addItem("tags", .string("b")), to: "---\ntags:\n  - yes # sim\n  - 0755\nfim: 1\n---\n")
            == "---\ntags:\n  - yes # sim\n  - 0755\n  - b\nfim: 1\n---\n")
        #expect(PropertyWriter.applying(.addItem("tags", .string("b")), to: "---\ntags:\n- a\n---\n") == "---\ntags:\n- a\n- b\n---\n")
        // A flow list stays one, with the new item quoted when a comma or bracket would split it.
        #expect(PropertyWriter.applying(.addItem("p", .string("[[B]]")), to: "---\np: ['[[A]]']\n---\n") == "---\np: ['[[A]]', \"[[B]]\"]\n---\n")
        #expect(PropertyWriter.applying(.addItem("p", .string("a, b")), to: "---\np: []\n---\n") == "---\np: [\"a, b\"]\n---\n")
        // An empty property, a single value, a missing key and a missing block become block lists.
        #expect(PropertyWriter.applying(.addItem("aliases", .string("Duna")), to: "---\naliases:\nb: 1\n---\n") == "---\naliases:\n  - Duna\nb: 1\n---\n")
        #expect(PropertyWriter.applying(.addItem("aliases", .string("B")), to: "---\naliases: 'A' # um\n---\n")
            == "---\naliases: # um\n  - 'A'\n  - B\n---\n")
        #expect(PropertyWriter.applying(.addItem("aliases", .string("B")), to: "---\nt: 1\n---\nTexto") == "---\nt: 1\naliases:\n  - B\n---\nTexto")
        #expect(PropertyWriter.applying(.addItem("aliases", .string("B")), to: "Texto") == "---\naliases:\n  - B\n---\nTexto")
        #expect(PropertyWriter.applying(.addItem("n", .string("x")), to: "---\r\nn:\r\n  - a\r\n---\r\n") == "---\r\nn:\r\n  - a\r\n  - x\r\n---\r\n")
    }

    @Test func renamesOnlyTheKey() {
        #expect(PropertyWriter.renaming("lido", to: "lido em 2026", in: note)
            == "---\ntitle: Duna\ntags:\n  - ficcao\n  - classico\nlido em 2026: false # ainda não\n---\n# Duna\n")
        #expect(PropertyWriter.renaming("title", to: "a: b", in: note).hasPrefix("---\n\"a: b\": Duna\n"))
        // A name another property has, or no name, leaves the note alone.
        #expect(PropertyWriter.renaming("title", to: "lido", in: note) == note)
        #expect(PropertyWriter.renaming("title", to: "", in: note) == note)
    }

    @Test func createsTheBlockForTheFirstProperty() {
        #expect(PropertyWriter.applying(.add("status"), to: "") == "---\nstatus:\n---\n")
        #expect(PropertyWriter.applying(.add("status"), to: "# Nota\n") == "---\nstatus:\n---\n# Nota\n")
        #expect(PropertyWriter.applying(.add("status"), to: "---\n---\n# Nota\n") == "---\nstatus:\n---\n# Nota\n")
        // Adding a property the note has leaves its value alone.
        #expect(PropertyWriter.applying(.add("lido"), to: note) == note)
    }

    @Test func writesJSONFrontmatterAsYAMLOnTheFirstEdit() throws {
        let json = "---\n{\"titulo\": \"Duna\", \"tags\": [\"a\", \"b\"], \"ano\": 1965, \"meta\": {\"isbn\": \"978\", \"lido\": true}, \"codigo\": \"0561\"}\n---\n# Duna\n"
        let edited = PropertyWriter.setting("ano", to: .number(1966), in: json)
        #expect(edited == "---\ntitulo: Duna\ntags:\n  - a\n  - b\nano: 1966\nmeta: {\"isbn\": \"978\", \"lido\": true}\ncodigo: \"0561\"\n---\n# Duna\n")
        var expected = BaseRecord.properties(in: json).values
        expected["ano"] = .number(1966)
        #expect(BaseRecord.properties(in: edited).values == expected)
        #expect(!NoteProperties.read(edited).isJSON)
        #expect(PropertyWriter.applying(.add("ano"), to: json) == json)
        #expect(PropertyWriter.removing("tags", in: json) == "---\ntitulo: Duna\nano: 1965\nmeta: {\"isbn\": \"978\", \"lido\": true}\ncodigo: \"0561\"\n---\n# Duna\n")
    }

    @Test func makesOneTextEditForTheBlock() {
        let caret = (note as NSString).length - 2
        let edit = PropertyWriter.textEdit(for: .set("lido", .bool(true)), in: note, caret: caret)
        #expect(edit?.range == NSRange(location: 0, length: (note as NSString).range(of: "# Duna").location))
        // `false` became `true`, one letter shorter.
        #expect(edit?.caret == caret - 1)
        #expect(edit.map { (note as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
            == PropertyWriter.setting("lido", to: .bool(true), in: note))

        let added = PropertyWriter.textEdit(for: .add("status"), in: "Texto", caret: 5)
        #expect(added == TextEdit(range: NSRange(location: 0, length: 0), replacement: "---\nstatus:\n---\n", caret: 21))
        #expect(PropertyWriter.textEdit(for: .set("lido", .bool(false)), in: note) == nil)
    }

    /// Every property of a note written back as it reads leaves the note unchanged, so a panel that commits a
    /// field nobody changed can't rewrite the file.
    @Test func writesBackEveryValueOfTheSampleVaultUnchanged() throws {
        for item in try VaultScanner.scan(sampleVault).allFiles where item.kind == .note {
            let text = try String(contentsOf: item.url, encoding: .utf8)
            let properties = NoteProperties.read(text)
            guard !properties.isJSON else { continue }
            for property in properties.properties where property.isEditable {
                let edited = PropertyWriter.setting(property.key, to: property.value, in: text)
                #expect(NoteProperties.read(edited).properties == properties.properties, "\(item.path) \(property.key)")
            }
        }
    }
}

@Suite struct PropertyTypeTests {
    @Test func readsTypedText() throws {
        #expect(try PropertyType.number.value(from: " 4,5 ") == .number(4.5))
        #expect(try PropertyType.number.value(from: "1200") == .number(1200))
        #expect(try PropertyType.checkbox.value(from: "true") == .bool(true))
        #expect(try PropertyType.date.value(from: "2026-12-01") == .date(BaseDates.parse("2026-12-01")!))
        #expect(try PropertyType.text.value(from: "[[Duna]]") == .link("Duna"))
        #expect(try PropertyType.text.value(from: "  ") == .null)
        #expect(try PropertyType.list.value(from: "a, [[B]], ,c") == .list([.string("a"), .link("B"), .string("c")]))
        #expect(try PropertyType.tags.value(from: "#ficcao, classico") == .list([.string("ficcao"), .string("classico")]))
    }

    @Test func rejectsTextOfTheWrongType() {
        #expect(throws: BaseError.self) { try PropertyType.number.value(from: "muitas") }
        #expect(throws: BaseError.self) { try PropertyType.number.value(from: "inf") }
        #expect(throws: BaseError.self) { try PropertyType.date.value(from: "amanhã") }
        #expect(throws: BaseError.self) { try PropertyType.checkbox.value(from: "talvez") }
    }

    /// A date typed in a cell has to exist, as one picked in Obsidian's date field does. `date()` still rolls
    /// 30 February over to 2 March, as JavaScript does.
    @Test(arguments: testZones) func refusesTypedDatesThatRollOver(zone: String) {
        inZone(zone) {
            for text in ["2026-02-30", "2026-04-31", "2025-12-31 24:00", "2026-11-01T24:00:00", "20260230", "202611012400"] {
                #expect(throws: BaseError.self, "\(text)") { try PropertyType.date.value(from: text) }
                #expect(throws: BaseError.self, "\(text)") { try PropertyType.dateTime.value(from: text) }
            }
            for text in ["2028-02-29", "2026-11-01T23:30-03:00", "2026-11-01 23:59:59Z", "20261101"] {
                #expect((try? PropertyType.dateTime.value(from: text)) == .date(BaseDates.parse(text)!), "\(text)")
            }
            #expect(evaluate(#"date("2026-02-30") == date("2026-03-02")"#) == .bool(true))
        }
        // Daylight saving skips 02:30 that day. The time moves forward instead of being refused.
        inZone("America/New_York") {
            #expect((try? PropertyType.dateTime.value(from: "2026-03-08 02:30")) == .date(BaseDates.parse("2026-03-08 02:30")!))
        }
    }

    @Test func editingTextReadsBackToTheSameValue() throws {
        let values: [(BaseValue, PropertyType)] = [
            (.number(412), .number), (.number(4.5), .number), (.date(BaseDates.parse("2026-08-15")!), .date),
            (.date(BaseDates.parse("2026-08-15 09:05")!), .dateTime), (.link("Duna"), .text),
            (.link(BaseLink(target: "Duna", subpath: "Enredo", display: .text("o livro"))), .text), (.string("Frank Herbert"), .text),
            (.list([.string("ficcao"), .string("classico")]), .tags), (.bool(true), .checkbox),
        ]
        for (value, type) in values {
            #expect(try type.value(from: value.editingText) == value, "\(value.editingText)")
        }
    }

    @Test func onlyValuesThatSurviveEditingCanBeEdited() {
        #expect(BaseValue.list([.link("A"), .string("B")]).survivesEditing(forKey: "relacionados"))
        // List items come back as text, so a number in a list would turn into "3".
        #expect(!BaseValue.list([.string("B"), .number(3)]).survivesEditing(forKey: "relacionados"))
        // Commas separate list items, so an item with a comma would come back as two.
        #expect(!BaseValue.list([.string("Tolkien, J.R.R."), .string("B")]).survivesEditing(forKey: "autores"))
        #expect(!BaseValue.object(["a": .number(1)]).survivesEditing(forKey: "meta"))
        #expect(BaseValue.date(BaseDates.parse("2026-11-29 10:30:15")!).survivesEditing(forKey: "inicio"))

        // A link is written back with its heading and alias, but not with blanks inside its brackets.
        #expect(BaseValue.writesBackExactly(["[[A]]", "texto", 3, true]))
        #expect(BaseValue.writesBackExactly("[[Nota#Seção|Apelido]]"))
        #expect(!BaseValue.writesBackExactly("[[ Nota | Apelido ]]"))
        #expect(!BaseValue.writesBackExactly(["[[A |x]]", "Tolkien, J.R.R.", 3]))
    }

    @Test func infersTheTypeFromValues() {
        #expect(PropertyType.inferred(forKey: "paginas", from: [.number(1), .null, .number(2), .string("?")]) == .number)
        #expect(PropertyType.inferred(forKey: "lido", from: [.bool(true), .null]) == .checkbox)
        #expect(PropertyType.inferred(forKey: "tags", from: []) == .tags)
        #expect(PropertyType.inferred(forKey: "vazio", from: [.null]) == .text)
    }

    @Test func readsTypesDeclaredInTheVault() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "types-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault.appending(path: ".obsidian"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vault) }
        try Data(#"{"types": {"paginas": "number", "lido": "checkbox", "aliases": "aliases", "x": "unknown"}}"#.utf8)
            .write(to: vault.appending(path: ".obsidian/types.json"))
        #expect(PropertyType.declared(inVault: vault) == ["paginas": .number, "lido": .checkbox, "aliases": .list])
    }
}
