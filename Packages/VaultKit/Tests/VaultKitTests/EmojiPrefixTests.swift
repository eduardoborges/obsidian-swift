import Testing
@testable import VaultKit

@Suite struct EmojiPrefixTests {
    @Test(arguments: [
        ("🏠 Pessoal", "🏠", "Pessoal"),
        ("🩺 Saude", "🩺", "Saude"),
        ("🗂️ Arquivo", "🗂️", "Arquivo"),
        ("👨‍👩‍👧 Família", "👨‍👩‍👧", "Família"),
        ("🇧🇷 Brasil", "🇧🇷", "Brasil"),
        ("1️⃣ Primeiro", "1️⃣", "Primeiro"),
        ("📝Templates", "📝", "Templates"),
    ])
    func splitsTheEmojiFromTheName(name: String, emoji: String, rest: String) throws {
        let split = try #require(EmojiPrefix.split(name))
        #expect(split.emoji == emoji)
        #expect(split.rest == rest)
    }

    @Test(arguments: ["Pessoal", "1. Projetos", "© Docs", "#Tags", "🏠", "🏠  ", ""])
    func leavesOtherNamesAlone(name: String) {
        #expect(EmojiPrefix.split(name) == nil)
    }
}
