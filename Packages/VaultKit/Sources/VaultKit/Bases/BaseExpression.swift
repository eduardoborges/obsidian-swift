import Foundation

/// A parsed filter or formula, such as `if(lido, 0, paginas)` or `file.inFolder("Leituras")`.
indirect enum BaseExpression: Equatable, Sendable {
    case literal(BaseValue)
    case list([BaseExpression])
    /// `{'name': value}`.
    case object([String: BaseExpression])
    case identifier(String)
    case member(BaseExpression, String)
    case index(BaseExpression, BaseExpression)
    case call(BaseExpression, [BaseExpression])
    case unary(String, BaseExpression)
    case binary(String, BaseExpression, BaseExpression)

    static func parse(_ source: String) throws(BaseError) -> BaseExpression {
        var parser = Parser(tokens: try Lexer.tokens(in: source))
        let expression = try parser.expression()
        guard parser.peek == .end else { throw .syntax("Unexpected \(parser.peek) in \(source)") }
        return expression
    }

    /// The function `source` ends by calling, like `duration` in `if(lido, duration("1d")`. Nil when it
    /// ends with anything else, a method call included, or doesn't lex.
    static func trailingFunction(in source: String) -> String? {
        guard let tokens = try? Lexer.tokens(in: source).dropLast(), tokens.last == .symbol(")") else { return nil }
        var depth = 0
        for index in tokens.indices.reversed() {
            if tokens[index] == .symbol(")") { depth += 1 }
            guard tokens[index] == .symbol("(") else { continue }
            depth -= 1
            guard depth == 0 else { continue }
            guard index > tokens.startIndex, case .identifier(let name) = tokens[index - 1] else { return nil }
            if index - 1 > tokens.startIndex, tokens[index - 2] == .symbol(".") { return nil }
            return name
        }
        return nil
    }
}

public enum BaseError: Error, Equatable, Sendable {
    case syntax(String)
    case evaluation(String)
    case invalidFile(String)

    public var message: String {
        switch self {
        case .syntax(let message), .evaluation(let message), .invalidFile(let message): message
        }
    }
}

private enum Token: Equatable, CustomStringConvertible {
    case number(Double)
    case string(String)
    case identifier(String)
    case symbol(String)
    case regex(String, flags: String)
    case end

    var description: String {
        switch self {
        case .number(let number): BaseValue.plain(number)
        case .string(let string): "\"\(string)\""
        case .identifier(let name): name
        case .symbol(let symbol): "'\(symbol)'"
        case .regex(let pattern, let flags): "/\(pattern)/\(flags)"
        case .end: "end of formula"
        }
    }
}

private enum Lexer {
    static let symbols = ["==", "!=", ">=", "<=", "&&", "||", "(", ")", "[", "]", "{", "}", ":", ",", ".", "+", "-", "*", "/", "%", "!", ">", "<"]

    static func tokens(in source: String) throws(BaseError) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(source)

        while let character = rest.first {
            if character.isWhitespace {
                rest.removeFirst()
            } else if character.isNumber, character.isASCII {
                let isDigit = { (character: Character) in character.isASCII && character.isNumber }
                var literal = rest.prefix(while: isDigit)
                // `3.14` is a number, but in `2.round()` the dot calls a method.
                let afterInteger = rest.dropFirst(literal.count)
                if afterInteger.first == ".", let next = afterInteger.dropFirst().first, isDigit(next) {
                    let fraction = afterInteger.dropFirst().prefix(while: isDigit)
                    literal = rest.prefix(literal.count + 1 + fraction.count)
                }
                tokens.append(.number(Double(literal) ?? 0))
                rest = rest.dropFirst(literal.count)
            } else if character == "\"" || character == "'" {
                rest.removeFirst()
                var string = ""
                while let next = rest.first, next != character {
                    rest.removeFirst()
                    if next == "\\", let escaped = rest.first {
                        rest.removeFirst()
                        string.append(escaped == "n" ? "\n" : escaped)
                    } else {
                        string.append(next)
                    }
                }
                guard !rest.isEmpty else { throw .syntax("Unclosed string in \(source)") }
                rest.removeFirst()
                tokens.append(.string(string))
            } else if character.isLetter || character == "_" || character == "$" {
                let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
                tokens.append(.identifier(String(name)))
                rest = rest.dropFirst(name.count)
            } else if character == "/", expectsOperand(after: tokens.last) {
                // Where a value can start, `/` opens a regular expression rather than dividing.
                let (pattern, flags, length) = try regex(in: rest, source: source)
                tokens.append(.regex(pattern, flags: flags))
                rest = rest.dropFirst(length)
            } else if let symbol = symbols.first(where: { rest.hasPrefix($0) }) {
                tokens.append(.symbol(symbol))
                rest = rest.dropFirst(symbol.count)
            } else {
                throw .syntax("Unexpected \(character) in \(source)")
            }
        }
        return tokens + [.end]
    }

    private static func expectsOperand(after token: Token?) -> Bool {
        switch token {
        case nil: true
        case .symbol(let symbol): ![")", "]", "}"].contains(symbol)
        default: false
        }
    }

    /// `/pattern/flags`, with the pattern's escapes kept for the regex engine. A `/` inside `[...]` doesn't end it.
    private static func regex(in rest: Substring, source: String) throws(BaseError) -> (String, String, Int) {
        var pattern = ""
        var inClass = false
        var index = rest.index(after: rest.startIndex)
        while index < rest.endIndex {
            let character = rest[index]
            if character == "\\" {
                let next = rest.index(after: index)
                guard next < rest.endIndex else { break }
                pattern += "\\" + String(rest[next])
                index = rest.index(after: next)
                continue
            }
            if character == "/", !inClass {
                let flags = rest[rest.index(after: index)...].prefix { $0.isLetter }
                return (pattern, String(flags), rest.distance(from: rest.startIndex, to: index) + 1 + flags.count)
            }
            if character == "[" { inClass = true }
            if character == "]" { inClass = false }
            pattern.append(character)
            index = rest.index(after: index)
        }
        throw .syntax("Unclosed regular expression in \(source)")
    }
}

/// Precedence climbing: `||` binds loosest, then `&&`, equality, comparison, `+ -`, `* / %`.
private struct Parser {
    let tokens: [Token]
    var position = 0

    static let precedence: [String: Int] = [
        "||": 1, "&&": 2, "==": 3, "!=": 3, "<": 4, ">": 4, "<=": 4, ">=": 4, "+": 5, "-": 5, "*": 6, "/": 6, "%": 6,
    ]

    var peek: Token { tokens[position] }

    mutating func next() -> Token {
        defer { position += 1 }
        return tokens[position]
    }

    mutating func expect(_ symbol: String) throws(BaseError) {
        guard next() == .symbol(symbol) else { throw .syntax("Expected '\(symbol)'") }
    }

    mutating func expression(minimum: Int = 1) throws(BaseError) -> BaseExpression {
        var left = try unary()
        while case .symbol(let symbol) = peek, let precedence = Self.precedence[symbol], precedence >= minimum {
            position += 1
            let right = try expression(minimum: precedence + 1)
            left = .binary(symbol, left, right)
        }
        return left
    }

    mutating func unary() throws(BaseError) -> BaseExpression {
        if case .symbol(let symbol) = peek, symbol == "!" || symbol == "-" {
            position += 1
            return .unary(symbol, try unary())
        }
        return try postfix(try primary())
    }

    mutating func postfix(_ base: BaseExpression) throws(BaseError) -> BaseExpression {
        var expression = base
        while true {
            switch peek {
            case .symbol("."):
                position += 1
                guard case .identifier(let name) = next() else { throw .syntax("Expected a name after '.'") }
                expression = .member(expression, name)
            case .symbol("("):
                position += 1
                expression = .call(expression, try arguments(closing: ")"))
            case .symbol("["):
                position += 1
                let index = try self.expression()
                try expect("]")
                expression = .index(expression, index)
            default:
                return expression
            }
        }
    }

    mutating func primary() throws(BaseError) -> BaseExpression {
        switch next() {
        case .number(let number): return .literal(.number(number))
        case .string(let string): return .literal(.string(string))
        case .regex(let pattern, let flags): return .literal(.regex(pattern: pattern, flags: flags))
        case .identifier("true"): return .literal(.bool(true))
        case .identifier("false"): return .literal(.bool(false))
        case .identifier("null"): return .literal(.null)
        case .identifier(let name): return .identifier(name)
        case .symbol("("):
            let inner = try expression()
            try expect(")")
            return inner
        case .symbol("["):
            return .list(try arguments(closing: "]"))
        case .symbol("{"):
            return .object(try entries())
        case let token:
            throw .syntax("Unexpected \(token)")
        }
    }

    /// The entries of an object literal after its `{`. A key is quoted or a bare name, and a key written twice
    /// takes its last value, as in JavaScript.
    mutating func entries() throws(BaseError) -> [String: BaseExpression] {
        var entries: [String: BaseExpression] = [:]
        if peek == .symbol("}") {
            position += 1
            return entries
        }
        while true {
            let key: String
            switch next() {
            case .string(let name), .identifier(let name): key = name
            case let token: throw .syntax("Expected a key in an object, not \(token)")
            }
            try expect(":")
            entries[key] = try expression()
            switch next() {
            case .symbol(","): continue
            case .symbol("}"): return entries
            default: throw .syntax("Expected ',' or '}'")
            }
        }
    }

    mutating func arguments(closing: String) throws(BaseError) -> [BaseExpression] {
        var arguments: [BaseExpression] = []
        if peek == .symbol(closing) {
            position += 1
            return arguments
        }
        while true {
            arguments.append(try expression())
            switch next() {
            case .symbol(","): continue
            case .symbol(closing): return arguments
            default: throw .syntax("Expected ',' or '\(closing)'")
            }
        }
    }
}
