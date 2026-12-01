import Testing
@testable import VaultKit

struct TagSyntaxTests {
    private func tags(_ text: String) -> [String] {
        InlineScanner.matches(in: text).compactMap { match in
            if case .tag(let name) = match.kind { name } else { nil }
        }
    }

    @Test func acceptsEmojiAndSymbols() {
        #expect(tags("Lendo #📚 e #ideia/💡 hoje") == ["📚", "ideia/💡"])
        #expect(tags("#família-👨‍👩‍👧 #🇧🇷") == ["família-👨‍👩‍👧", "🇧🇷"])
        #expect(tags("#preço€ #temp°") == ["preço€", "temp°"])
    }

    @Test func endsAtPunctuation() {
        #expect(tags("Veja #tag. E #outra, e #mais’s.") == ["tag", "outra", "mais"])
        #expect(tags("(#entre) #a!b #c?") == ["a", "c"])
        #expect(tags("#tag—resto #日本語、次") == ["tag", "日本語"])
    }

    @Test func keepsTheOldRules() {
        #expect(tags("#2026 #y2026 a#b # titulo ## h") == ["y2026"])
        #expect(tags("#️⃣ não é tag") == [])
        #expect(tags("[[Nota#Seção]] #fora") == ["fora"])
    }

    @Test func completesEmojiTags() {
        #expect(LinkCompletion.isTagCharacter("📚"))
        #expect(!LinkCompletion.isTagCharacter("."))
    }
}
