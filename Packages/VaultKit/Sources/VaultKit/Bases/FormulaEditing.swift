import Foundation

extension BaseFile {
    /// A key for a new formula called `name`, so that `formula.<key>` reads as one name in an expression:
    /// lowercase ASCII letters, digits and underscores, starting with a letter. Accents and other scripts
    /// are spelled in ASCII (`Preço médio` gives `preco_medio`), and a key the base already has gets a
    /// number (`valor_2`, `valor_3`).
    public func newFormulaKey(for name: String) -> String {
        let ascii = name.applyingTransform(StringTransform(rawValue: "Any-Latin; Latin-ASCII"), reverse: false) ?? name
        var key = ""
        // Whole words, up to 32 characters, so a long name doesn't give a long key.
        for word in ascii.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
            let next = key.isEmpty ? String(word) : key + "_" + word
            guard next.count <= 32 else { break }
            key = next
        }
        if key.isEmpty {
            key = "formula"
        } else if key.first?.isLetter == false {
            // After `formula.` the lexer reads a digit as the start of a number.
            key = "f_" + key
        }

        let taken = Set(formulas.keys.map { $0.lowercased() })
        var candidate = key
        var number = 2
        while taken.contains(candidate) {
            candidate = "\(key)_\(number)"
            number += 1
        }
        return candidate
    }
}
