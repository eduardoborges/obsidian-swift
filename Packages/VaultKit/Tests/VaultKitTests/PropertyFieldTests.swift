import Foundation
import Testing
@testable import VaultKit

@Suite struct PropertyFieldTests {
    private func field(_ yaml: String, _ type: PropertyType) -> PropertyField {
        PropertyField(NoteProperties.read(yaml: "k: " + yaml)["k"]!, type: type)
    }

    @Test func showsEachTypeInItsField() {
        #expect(field("Frank Herbert", .text) == .text("Frank Herbert"))
        #expect(field("\"[[Duna|o livro]]\"", .text) == .text("[[Duna|o livro]]"))
        #expect(field("[a, \"[[B]]\", 3]", .list) == .list([.string("a"), .string("[[B]]"), .number(3)]))
        #expect(field("[ficcao, classico]", .tags) == .tags(["ficcao", "classico"]))
        #expect(field("412", .number) == .number(412))
        #expect(field("true", .checkbox) == .checkbox(true))
        #expect(field("2026-11-30", .date) == .date(BaseDates.parse("2026-11-30")!))
        #expect(field("2026-11-30T14:30", .dateTime) == .dateTime(BaseDates.parse("2026-11-30 14:30")!))
        #expect(field("{a: 1}", .text) == .nested("a: 1"))
    }

    @Test func readsQuotedValuesAsTheirType() {
        #expect(field("'2026-11-30'", .date) == .date(BaseDates.parse("2026-11-30")!))
        #expect(field("\"412\"", .number) == .number(412))
        #expect(field("\"false\"", .checkbox) == .checkbox(false))
    }

    @Test func emptyValuesShowAnEmptyField() {
        #expect(field("", .text) == .text(""))
        #expect(field("", .list) == .list([]))
        #expect(field("", .number) == .number(nil))
        #expect(field("", .checkbox) == .checkbox(false))
        #expect(field("", .date) == .date(nil))
    }

    /// The arrow keys and a new or renamed row give the keyboard to this field. A list row has only its add field.
    /// Checkboxes and dates take no typing, and a date picker's own arrows would change the date.
    @Test func saysWhichFieldTakesTheKeyboard() {
        #expect(field("Duna", .text).keyboardField == .value)
        #expect(field("412", .number).keyboardField == .value)
        #expect(field("abc", .number).keyboardField == .value)
        #expect(field("[a, b]", .list).keyboardField == .newItem)
        #expect(field("", .list).keyboardField == .newItem)
        #expect(field("[a]", .tags).keyboardField == .newItem)
        #expect(field("true", .checkbox).keyboardField == nil)
        #expect(field("2026-11-30", .date).keyboardField == nil)
        #expect(field("", .dateTime).keyboardField == nil)
        #expect(field("{a: 1}", .text).keyboardField == nil)
    }

    @Test func aSingleValueIsAOneItemList() {
        #expect(field("Duna", .list) == .list([.string("Duna")]))
        #expect(field("ficcao", .tags) == .tags(["ficcao"]))
    }

    @Test func flagsValuesTheTypeCantHold() {
        #expect(field("muitas", .number) == .mismatch("muitas"))
        #expect(field("talvez", .checkbox) == .mismatch("talvez"))
        #expect(field("amanhã", .date) == .mismatch("amanhã"))
        #expect(field("[a, b]", .text) == .mismatch("a, b"))
    }

    @Test func findsLinksAndAddresses() {
        #expect(PropertyField.link(in: "[[Duna#Enredo|o livro]]") == WikiLink(target: "Duna", heading: "Enredo", alias: "o livro"))
        #expect(PropertyField.link(in: "[[A]] e [[B]]") == nil)
        #expect(PropertyField.webAddress(in: "https://obsidian.md")?.host() == "obsidian.md")
        #expect(PropertyField.webAddress(in: "obsidian") == nil)
    }
}

@Suite struct PropertyTypeResolutionTests {
    @Test func fixedTypesWinOverEverything() {
        #expect(PropertyType.resolved(forKey: "tags", declared: ["tags": .text]) == .tags)
        #expect(PropertyType.resolved(forKey: "aliases", declared: [:]) == .list)
        #expect(PropertyType.resolved(forKey: "cssclasses", declared: [:]) == .list)
    }

    @Test func declaredTypesWinOverTheValues() {
        let catalog = PropertyCatalog(inferredTypes: ["nota": .text])
        #expect(PropertyType.resolved(forKey: "nota", declared: ["nota": .number], catalog: catalog, value: .string("x")) == .number)
    }

    @Test func otherwiseTheVaultsValuesDecide() {
        let catalog = PropertyCatalog(inferredTypes: ["valor": .number])
        // Empty here, but a number in other notes.
        #expect(PropertyType.resolved(forKey: "valor", declared: [:], catalog: catalog, value: .null) == .number)
        // A property no note fills in yet goes by its own value.
        #expect(PropertyType.resolved(forKey: "novo", declared: [:], catalog: catalog, value: .bool(true)) == .checkbox)
        #expect(PropertyType.resolved(forKey: "quando", declared: [:], value: .string("2026-11-30")) == .date)
    }

    @Test func catalogsTheVaultsProperties() async throws {
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(sampleVault).allFiles)
        let catalog = await index.propertyCatalog()
        #expect(catalog.names.first == "tags")
        #expect(Set(catalog.names).isSuperset(of: ["tags", "status"]))
        #expect(catalog.inferredTypes["tags"] == .tags)
    }

    @Test func ordersNamesByUse() {
        let item = VaultItem(url: URL(filePath: "/a.md"), path: "a.md", kind: .note, children: nil)
        let records = [
            BaseRecord(item: item, text: "---\nb: 1\nc: x\n---\n", size: 0, created: nil, modified: nil),
            BaseRecord(item: item, text: "---\nb: 2\na:\n---\n", size: 0, created: nil, modified: nil),
        ]
        let catalog = PropertyCatalog(records: records)
        #expect(catalog.names == ["b", "a", "c"])
        #expect(catalog.inferredTypes == ["b": .number, "c": .text])
    }
}
