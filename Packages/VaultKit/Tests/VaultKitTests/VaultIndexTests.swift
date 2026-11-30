import Foundation
import Testing
@testable import VaultKit

@Suite struct VaultIndexTests {
    @Test func readsEveryNoteOnce() async throws {
        let files = try VaultScanner.scan(sampleVault).allFiles
        let index = VaultIndex()

        #expect(await index.update(files: files) == Set(files.map(\.path)))
        let notes = files.filter { $0.kind == .note }.count
        #expect(await index.readCount == notes)

        #expect(await index.update(files: files).isEmpty)
        _ = await index.records(for: files)
        #expect(await index.readCount == notes)
    }

    @Test func keepsMetadataTextAndFileInfo() async throws {
        let tree = try VaultScanner.scan(sampleVault)
        let index = VaultIndex()
        await index.update(files: tree.allFiles)

        let welcome = try #require(await index.entry(atPath: "Bem-vindo.md"))
        let text = try NoteStore.load(welcome.item.url).text
        #expect(welcome.text == text)
        #expect(welcome.metadata == NoteMetadata(text: text))

        let image = try #require(await index.entry(atPath: "Anexos/grafico-cargas.png"))
        #expect(image.metadata == nil)
        #expect(image.text.isEmpty)
        let attributes = try image.item.url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        #expect(image.record.size == attributes.fileSize)
        #expect(image.record.modified == attributes.contentModificationDate)
        #expect(image.record.created == attributes.creationDate)
    }

    @Test func recordsMatchReadingEveryFile() async throws {
        let tree = try VaultScanner.scan(sampleVault)
        let base = try BaseFile.parse(try String(contentsOf: sampleVault.appending(path: "Leituras.base"), encoding: .utf8))
        let resolver = LinkResolver(tree: tree)
        let index = VaultIndex()

        let indexed = BaseQuery(base: base, basePath: "Leituras.base", records: await index.records(for: tree.allFiles), resolver: resolver)
        let read = BaseQuery(base: base, basePath: "Leituras.base", records: tree.allFiles.map(BaseRecord.load), resolver: resolver)
        for view in base.views {
            let (lhs, rhs) = (indexed.table(for: view), read.table(for: view))
            #expect(lhs.rows.map(\.item.path) == rhs.rows.map(\.item.path))
            #expect(lhs.rows.map(\.cells) == rhs.rows.map(\.cells))
            #expect(lhs.summaries.map { $0?.value } == rhs.summaries.map { $0?.value })
        }
    }

    @Test func warmIndexOpensABaseWithoutReadingNotes() async throws {
        let vault = try copyOfSampleVault()
        let tree = try VaultScanner.scan(vault)
        let files = tree.allFiles
        let base = try BaseFile.parse(try String(contentsOf: vault.appending(path: "Leituras.base"), encoding: .utf8))
        let index = VaultIndex()
        await index.update(files: files)
        func tables() async -> [[[BaseValue]]] {
            let query = BaseQuery(base: base, basePath: "Leituras.base", records: await index.records(for: files), resolver: LinkResolver(tree: tree))
            return base.views.map { query.table(for: $0).rows.map(\.cells) }
        }
        let before = await tables()

        // Any read now fails and would leave the notes without properties. Permissions don't change the date or size.
        let notes = files.filter { $0.kind == .note }
        for note in notes {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: note.url.path(percentEncoded: false))
        }
        defer {
            for note in notes {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: note.url.path(percentEncoded: false))
            }
        }

        #expect(!before.joined().isEmpty)
        #expect(await tables() == before)
    }

    @Test func readsAChangedNoteAgain() async throws {
        let vault = try copyOfSampleVault()
        // The same items before and after the edit, as the app keeps them between scans.
        let files = try VaultScanner.scan(vault).allFiles
        let index = VaultIndex()
        await index.update(files: files)
        let reads = await index.readCount

        try Data("# Ideias soltas\n\nAgora com #nova-tag e [[Duna]].\n".utf8).write(to: vault.appending(path: "Ideias soltas.md"))

        #expect(await index.update(files: files) == ["Ideias soltas.md"])
        #expect(await index.readCount == reads + 1)
        let metadata = try #require(await index.entry(atPath: "Ideias soltas.md")?.metadata)
        #expect(metadata.tags == ["nova-tag"])
        #expect(metadata.links == [IndexedLink(source: .wikiLink, target: "Duna")])
    }

    @Test func readsAgainANoteThatFailedToRead() async throws {
        let vault = try copyOfSampleVault()
        let files = try VaultScanner.scan(vault).allFiles
        let duna = vault.appending(path: "Leituras/Duna.md").path(percentEncoded: false)
        // Like an iCloud note read before it downloads: the read fails, then works with the same date and size.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: duna)
        let index = VaultIndex()
        await index.update(files: files)
        #expect(await index.entry(atPath: "Leituras/Duna.md")?.metadata == nil)
        // Failing again is no change.
        #expect(await index.update(files: files).isEmpty)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: duna)

        #expect(await index.update(files: files) == ["Leituras/Duna.md"])
        #expect(await index.entry(atPath: "Leituras/Duna.md")?.record.properties["autor"] == .string("Frank Herbert"))
    }

    @Test func doesNotReadAgainANoteThatIsNotText() async throws {
        let vault = try copyOfSampleVault()
        try Data([0xFF, 0xFE, 0x00]).write(to: vault.appending(path: "Binário.md"))
        let files = try VaultScanner.scan(vault).allFiles
        let index = VaultIndex()
        await index.update(files: files)
        let reads = await index.readCount

        #expect(await index.update(files: files).isEmpty)
        #expect(await index.readCount == reads)
    }

    @Test func reportsAChangeThatRecordsReadFirst() async throws {
        let vault = try copyOfSampleVault()
        let files = try VaultScanner.scan(vault).allFiles
        let index = VaultIndex()
        await index.update(files: files)

        try Data("---\ntipo: livro\n---\n".utf8).write(to: vault.appending(path: "Leituras/Duna.md"))
        _ = await index.records(for: files)

        #expect(await index.update(files: files) == ["Leituras/Duna.md"])
        #expect(await index.update(files: files).isEmpty)
    }

    @Test func addsCreatedNotes() async throws {
        let vault = try copyOfSampleVault()
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(vault).allFiles)
        let reads = await index.readCount

        try Data("# Nova\n#criada".utf8).write(to: vault.appending(path: "Diário/Nova.md"))

        #expect(await index.update(files: try VaultScanner.scan(vault).allFiles) == ["Diário/Nova.md"])
        #expect(await index.readCount == reads + 1)
        #expect(await index.entry(atPath: "Diário/Nova.md")?.metadata?.tags == ["criada"])
    }

    @Test func dropsDeletedFiles() async throws {
        let vault = try copyOfSampleVault()
        let files = try VaultScanner.scan(vault).allFiles
        let index = VaultIndex()
        await index.update(files: files)

        try FileManager.default.removeItem(at: vault.appending(path: "Leituras/Duna.md"))
        try FileManager.default.removeItem(at: vault.appending(path: "Anexos/grafico-cargas.png"))

        #expect(await index.update(files: try VaultScanner.scan(vault).allFiles) == ["Leituras/Duna.md", "Anexos/grafico-cargas.png"])
        #expect(await index.entry(atPath: "Leituras/Duna.md") == nil)
        // A file deleted after the scan is gone from the records too.
        try FileManager.default.removeItem(at: vault.appending(path: "Leituras/Sapiens.md"))
        #expect(await !index.records(for: files).contains { $0.item.path == "Leituras/Sapiens.md" })
    }

    @Test func movesRenamedNotes() async throws {
        let vault = try copyOfSampleVault()
        let index = VaultIndex()
        await index.update(files: try VaultScanner.scan(vault).allFiles)

        try FileManager.default.moveItem(at: vault.appending(path: "Leituras/Duna.md"), to: vault.appending(path: "Leituras/Duna (1965).md"))

        #expect(await index.update(files: try VaultScanner.scan(vault).allFiles) == ["Leituras/Duna.md", "Leituras/Duna (1965).md"])
        #expect(await index.entry(atPath: "Leituras/Duna.md") == nil)
        #expect(await index.entry(atPath: "Leituras/Duna (1965).md")?.record.properties["autor"] == .string("Frank Herbert"))
    }
}
