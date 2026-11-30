import Foundation
import Testing
@testable import VaultKit

@Suite struct PropertyTypeDeclarationTests {
    @Test func addsTheTypeAndKeepsTheRest() throws {
        let written = """
        {
          "types": {
            "aliases": "aliases",
            "cssclasses": "multitext",
            "nota": "number"
          },
          "outra": [1, {"x": null}]
        }
        """
        #expect(try PropertyType.declaring(.dateTime, forKey: "inicio", in: written) == """
        {
          "types": {
            "aliases": "aliases",
            "cssclasses": "multitext",
            "nota": "number",
            "inicio": "datetime"
          },
          "outra": [
            1,
            {
              "x": null
            }
          ]
        }
        """)
        #expect(try PropertyType.declaring(.checkbox, forKey: "nota", in: written)?.contains(#""nota": "checkbox""#) == true)
        #expect(try PropertyType.declaring(.number, forKey: "nota", in: written) == nil)
    }

    @Test func createsTheFile() throws {
        #expect(try PropertyType.declaring(.list, forKey: "autores", in: nil) == "{\n  \"types\": {\n    \"autores\": \"multitext\"\n  }\n}")
        #expect(try PropertyType.declaring(.list, forKey: "autores", in: "{}") == "{\n  \"types\": {\n    \"autores\": \"multitext\"\n  }\n}")
    }

    @Test func leavesAFileItCantReadAlone() {
        #expect(throws: JSONObjectTextError.self) { try PropertyType.declaring(.text, forKey: "a", in: "{\"types\": ") }
        #expect(throws: JSONObjectTextError.self) { try PropertyType.declaring(.text, forKey: "a", in: "[]") }
        #expect(throws: JSONObjectTextError.self) { try PropertyType.declaring(.text, forKey: "a", in: "{\"types\": [1]}") }
    }

    @Test func writesTheVaultsFile() throws {
        let vault = FileManager.default.temporaryDirectory.appending(path: "declare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vault) }

        try PropertyType.declare(.number, forKey: "paginas", inVault: vault)
        try PropertyType.declare(.dateTime, forKey: "inicio", inVault: vault)
        #expect(PropertyType.declared(inVault: vault) == ["paginas": .number, "inicio": .dateTime])
        #expect(PropertyType.dateTime.obsidianName == "datetime")
        for type in PropertyType.choices + [.tags] {
            #expect(PropertyType(obsidianName: type.obsidianName) == type)
        }
    }
}
