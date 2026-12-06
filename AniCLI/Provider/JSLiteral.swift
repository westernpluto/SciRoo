import Foundation

/// A value from a JavaScript object literal, as SvelteKit inlines page data (Miruro does):
/// unquoted keys, `void 0`, and references to hoisted variables such as `subtitles:a`.
nonisolated indirect enum JSValue: Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSValue])
    case object([String: JSValue])
    /// An identifier or expression the parser doesn't evaluate (`a`, `a[0]`, `new Date(…)`).
    case reference(String)

    subscript(key: String) -> JSValue? {
        if case .object(let dictionary) = self { return dictionary[key] }
        return nil
    }

    var array: [JSValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var object: [String: JSValue]? {
        if case .object(let dictionary) = self { return dictionary }
        return nil
    }

    /// Strings as they are, numbers without a trailing ".0".
    var string: String? {
        switch self {
        case .string(let value): value
        case .number(let value):
            value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        default: nil
        }
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// Objects at any depth (this one included) that satisfy `predicate`, in document order.
    /// A match isn't searched further, so nested lists aren't counted twice.
    func objects(where predicate: ([String: JSValue]) -> Bool) -> [[String: JSValue]] {
        switch self {
        case .object(let dictionary):
            if predicate(dictionary) { return [dictionary] }
            return dictionary.keys.sorted().flatMap { dictionary[$0]!.objects(where: predicate) }
        case .array(let values):
            return values.flatMap { $0.objects(where: predicate) }
        default:
            return []
        }
    }

    /// The first value stored under `key` at any depth.
    func first(_ key: String) -> JSValue? {
        switch self {
        case .object(let dictionary):
            if let value = dictionary[key] { return value }
            for name in dictionary.keys.sorted() {
                if let found = dictionary[name]!.first(key) { return found }
            }
            return nil
        case .array(let values):
            for value in values {
                if let found = value.first(key) { return found }
            }
            return nil
        default:
            return nil
        }
    }
}

nonisolated enum JSLiteral {
    /// Parses the literal that starts at `index` (leading whitespace is skipped).
    /// Returns the value and the index just past it.
    static func parse(_ text: String, at index: String.Index) -> (value: JSValue, end: String.Index)? {
        let bytes = Array(text.utf8)
        guard let parsed = parse(bytes, at: offset(of: index, in: text)) else { return nil }
        return (parsed.value, text.utf8.index(text.utf8.startIndex, offsetBy: parsed.end))
    }

    static func parse(_ text: String) -> JSValue? {
        parse(Array(text.utf8), at: 0)?.value
    }

    /// Every value that follows the key `marker` (e.g. `items:`; not `entityitems:`), with where
    /// the key starts and the text that comes right after the value.
    static func values(after marker: String, in text: String)
        -> [(value: JSValue, start: String.Index, following: Substring)] {
        let bytes = Array(text.utf8)
        var results: [(JSValue, String.Index, Substring)] = []
        var searchStart = text.startIndex
        while let range = text.range(of: marker, range: searchStart..<text.endIndex) {
            searchStart = range.upperBound
            if range.lowerBound > text.startIndex,
               let before = text[text.index(before: range.lowerBound)].unicodeScalars.first,
               CharacterSet.alphanumerics.contains(before) || before == "_" || before == "$" {
                continue
            }
            if let parsed = parse(bytes, at: offset(of: range.upperBound, in: text)) {
                let end = text.utf8.index(text.utf8.startIndex, offsetBy: parsed.end)
                results.append((parsed.value, range.lowerBound, text[end...].prefix(64)))
            }
        }
        return results
    }

    /// Hoisted assignments such as `a[0]={…};a[1]={…}`, collected into an array (devalue output).
    static func hoistedArray(named name: String, in text: String) -> [JSValue] {
        let pattern = "(?<![A-Za-z0-9_$.])" + NSRegularExpression.escapedPattern(for: name) + #"\[(\d+)\]\s*=(?!=)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let bytes = Array(text.utf8)
        var items: [(Int, JSValue)] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let indexRange = Range(match.range(at: 1), in: text),
                  let position = Int(text[indexRange]),
                  let end = Range(match.range, in: text)?.upperBound,
                  let parsed = parse(bytes, at: offset(of: end, in: text))
            else { continue }
            items.append((position, parsed.value))
        }
        return items.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private static func parse(_ bytes: [UInt8], at offset: Int) -> (value: JSValue, end: Int)? {
        var parser = Parser(bytes: bytes, position: offset)
        guard let value = parser.parseValue(depth: 0) else { return nil }
        return (value, parser.position)
    }

    private static func offset(of index: String.Index, in text: String) -> Int {
        text.utf8.distance(from: text.utf8.startIndex, to: index)
    }

    private struct Parser {
        let bytes: [UInt8]
        var position: Int
        static let maxDepth = 256

        private var current: UInt8? { position < bytes.count ? bytes[position] : nil }

        mutating func skipWhitespace() {
            while let byte = current {
                if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
                    position += 1
                } else if byte == UInt8(ascii: "/"), position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "*") {
                    position += 2
                    while position + 1 < bytes.count, !(bytes[position] == UInt8(ascii: "*") && bytes[position + 1] == UInt8(ascii: "/")) {
                        position += 1
                    }
                    position = min(position + 2, bytes.count)
                } else {
                    return
                }
            }
        }

        mutating func parseValue(depth: Int) -> JSValue? {
            guard depth < Self.maxDepth else { return nil }
            skipWhitespace()
            guard let byte = current else { return nil }
            switch byte {
            case UInt8(ascii: "{"): return parseObject(depth: depth)
            case UInt8(ascii: "["): return parseArray(depth: depth)
            case UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "`"):
                return parseString().map(JSValue.string)
            case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."), UInt8(ascii: "0")...UInt8(ascii: "9"):
                return parseNumber()
            default:
                return parseWord(depth: depth)
            }
        }

        private mutating func parseObject(depth: Int) -> JSValue? {
            position += 1 // {
            var dictionary: [String: JSValue] = [:]
            while true {
                skipWhitespace()
                guard let byte = current else { return nil }
                if byte == UInt8(ascii: "}") { position += 1; return .object(dictionary) }
                if byte == UInt8(ascii: ",") { position += 1; continue }
                guard let key = parseKey() else { return nil }
                skipWhitespace()
                guard current == UInt8(ascii: ":") else { return nil }
                position += 1
                guard let value = parseValue(depth: depth + 1) else { return nil }
                dictionary[key] = value
            }
        }

        private mutating func parseArray(depth: Int) -> JSValue? {
            position += 1 // [
            var values: [JSValue] = []
            var expectingValue = true
            while true {
                skipWhitespace()
                guard let byte = current else { return nil }
                if byte == UInt8(ascii: "]") { position += 1; return .array(values) }
                if byte == UInt8(ascii: ",") {
                    if expectingValue { values.append(.null) } // hole: [1,,2]
                    expectingValue = true
                    position += 1
                    continue
                }
                guard let value = parseValue(depth: depth + 1) else { return nil }
                values.append(value)
                expectingValue = false
            }
        }

        private mutating func parseKey() -> String? {
            guard let byte = current else { return nil }
            if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") { return parseString() }
            let start = position
            while let c = current, Self.isIdentifier(c) { position += 1 }
            guard position > start else { return nil }
            return String(decoding: bytes[start..<position], as: UTF8.self)
        }

        private mutating func parseString() -> String? {
            guard let quote = current else { return nil }
            position += 1
            var output: [UInt8] = []
            while let byte = current {
                position += 1
                if byte == quote { return String(decoding: output, as: UTF8.self) }
                guard byte == UInt8(ascii: "\\") else { output.append(byte); continue }
                guard let escaped = current else { return nil }
                position += 1
                switch escaped {
                case UInt8(ascii: "n"): output.append(0x0A)
                case UInt8(ascii: "t"): output.append(0x09)
                case UInt8(ascii: "r"): output.append(0x0D)
                case UInt8(ascii: "b"): output.append(0x08)
                case UInt8(ascii: "f"): output.append(0x0C)
                case UInt8(ascii: "v"): output.append(0x0B)
                case UInt8(ascii: "0"): output.append(0x00)
                case UInt8(ascii: "x"):
                    guard let value = readHex(count: 2) else { return nil }
                    output.append(contentsOf: Array(String(Character(UnicodeScalar(UInt8(value)))).utf8))
                case UInt8(ascii: "u"):
                    guard var scalar = readUnicodeEscape() else { return nil }
                    // surrogate pair: 😀
                    if (0xD800...0xDBFF).contains(scalar), current == UInt8(ascii: "\\"),
                       position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "u") {
                        let save = position
                        position += 2
                        if let low = readUnicodeEscape(), (0xDC00...0xDFFF).contains(low) {
                            scalar = 0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00)
                        } else {
                            position = save
                        }
                    }
                    let character = UnicodeScalar(scalar).map { String(Character($0)) } ?? "\u{FFFD}"
                    output.append(contentsOf: Array(character.utf8))
                case 0x0A: break // line continuation
                default: output.append(escaped) // \" \' \\ \/ and anything else
                }
            }
            return nil
        }

        private mutating func readUnicodeEscape() -> UInt32? {
            if current == UInt8(ascii: "{") { // \u{1F600}
                position += 1
                var value: UInt32 = 0
                while let byte = current, byte != UInt8(ascii: "}") {
                    guard let digit = Self.hexValue(byte) else { return nil }
                    value = value * 16 + UInt32(digit)
                    position += 1
                }
                position += 1
                return value
            }
            return readHex(count: 4)
        }

        private mutating func readHex(count: Int) -> UInt32? {
            guard position + count <= bytes.count else { return nil }
            var value: UInt32 = 0
            for _ in 0..<count {
                guard let digit = Self.hexValue(bytes[position]) else { return nil }
                value = value * 16 + UInt32(digit)
                position += 1
            }
            return value
        }

        private mutating func parseNumber() -> JSValue? {
            let start = position
            while let byte = current,
                  Self.isIdentifier(byte) || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") {
                // stop at a sign that isn't part of an exponent
                if (byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+")), position > start,
                   !(bytes[position - 1] == UInt8(ascii: "e") || bytes[position - 1] == UInt8(ascii: "E")) { break }
                position += 1
            }
            let text = String(decoding: bytes[start..<position], as: UTF8.self).replacingOccurrences(of: "_", with: "")
            if let value = Double(text) { return .number(value) }
            if text.hasPrefix("0x") || text.hasPrefix("0X"), let value = Int(text.dropFirst(2), radix: 16) { return .number(Double(value)) }
            return .reference(text)
        }

        /// Keywords, identifiers and expressions this parser skips over.
        private mutating func parseWord(depth: Int) -> JSValue? {
            let start = position
            while let byte = current, Self.isIdentifier(byte) || byte == UInt8(ascii: ".") { position += 1 }
            guard position > start else { return nil }
            let word = String(decoding: bytes[start..<position], as: UTF8.self)
            switch word {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null", "undefined": return .null
            case "NaN": return .number(.nan)
            case "Infinity": return .number(.infinity)
            case "void":
                _ = parseValue(depth: depth + 1) // void 0
                return .null
            case "new":
                skipWhitespace()
                let constructor = parseWord(depth: depth + 1)
                if case .reference(let name)? = constructor { return .reference("new " + name) }
                return .reference("new")
            default:
                break
            }
            var expression = word
            // member access and calls: a[0], f(…), Object.assign(…)
            while let byte = current, byte == UInt8(ascii: "[") || byte == UInt8(ascii: "(") {
                let open = position
                guard skipBalanced() else { return nil }
                expression += String(decoding: bytes[open..<position], as: UTF8.self)
            }
            return .reference(expression)
        }

        /// Skips a bracketed group, honouring nested brackets and strings.
        private mutating func skipBalanced() -> Bool {
            var stack: [UInt8] = []
            while let byte = current {
                switch byte {
                case UInt8(ascii: "("), UInt8(ascii: "["), UInt8(ascii: "{"):
                    stack.append(byte)
                    position += 1
                case UInt8(ascii: ")"), UInt8(ascii: "]"), UInt8(ascii: "}"):
                    position += 1
                    _ = stack.popLast()
                    if stack.isEmpty { return true }
                case UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "`"):
                    guard parseString() != nil else { return false }
                default:
                    position += 1
                }
            }
            return false
        }

        private static func isIdentifier(_ byte: UInt8) -> Bool {
            (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "$")
                || byte >= 0x80
        }

        private static func hexValue(_ byte: UInt8) -> Int? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): Int(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): Int(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): Int(byte - UInt8(ascii: "A") + 10)
            default: nil
            }
        }
    }
}
