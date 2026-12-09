import Foundation
#if canImport(Glibc)
import Glibc // memmem
#endif

/// Compiled regular expressions are cached: the scraper applies the same handful of patterns
/// to every chunk of a page. NSRegularExpression is immutable and thread-safe once built.
nonisolated private final class RegexCache: @unchecked Sendable {
    static let shared = RegexCache()
    private let lock = NSLock()
    private var storage: [String: NSRegularExpression] = [:]

    func regex(_ pattern: String, options: NSRegularExpression.Options) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let hit = storage[key] { return hit }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        storage[key] = compiled
        return compiled
    }
}

nonisolated extension String {
    /// Capture groups of the first match of `pattern`, or nil when it doesn't match.
    /// `.` matches newlines by default, like the flattened pages ani-cli runs sed over.
    func captures(_ pattern: String,
                  options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> [String]? {
        guard let regex = RegexCache.shared.regex(pattern, options: options),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self))
        else { return nil }
        return (1..<max(match.numberOfRanges, 1)).map { index in
            Range(match.range(at: index), in: self).map { String(self[$0]) } ?? ""
        }
    }

    /// Every match of `pattern` (for callers that need positions, not just captures).
    func regexMatches(_ pattern: String, options: NSRegularExpression.Options = []) -> [NSTextCheckingResult] {
        guard let regex = RegexCache.shared.regex(pattern, options: options) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self))
    }

    /// Capture groups of every match of `pattern`.
    func allCaptures(_ pattern: String,
                     options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> [[String]] {
        guard let regex = RegexCache.shared.regex(pattern, options: options) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).map { match in
            (1..<max(match.numberOfRanges, 1)).map { index in
                Range(match.range(at: index), in: self).map { String(self[$0]) } ?? ""
            }
        }
    }

    /// Decodes the HTML entities that appear in titles (named, decimal and hex). One pass over
    /// the UTF-8 bytes (entities are ASCII), copying everything else as it is.
    var htmlDecoded: String {
        let ampersand = UInt8(ascii: "&"), semicolon = UInt8(ascii: ";")
        guard utf8.contains(ampersand) else { return self }
        let bytes = Array(utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            guard bytes[index] == ampersand,
                  let end = bytes[(index + 1)..<min(index + 12, bytes.count)].firstIndex(of: semicolon),
                  let decoded = Self.entity(bytes[(index + 1)..<end])
            else {
                output.append(bytes[index])
                index += 1
                continue
            }
            output.append(contentsOf: decoded.utf8)
            index = end + 1
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func entity(_ name: ArraySlice<UInt8>) -> String? {
        let text = String(decoding: name, as: UTF8.self)
        if text.hasPrefix("#x") || text.hasPrefix("#X") {
            return UInt32(text.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
        }
        if text.hasPrefix("#") {
            return UInt32(text.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
        }
        switch text {
        case "amp": return "&"
        case "quot": return "\""
        case "apos": return "'"
        case "lt": return "<"
        case "gt": return ">"
        case "nbsp": return "\u{00A0}"
        default: return nil
        }
    }
}

nonisolated enum Obfuscation {
    /// The ZokoAnime embed ships its config as base64(json XOR "otaku-embed-v1").
    static let embedKey = Array("otaku-embed-v1".utf8)

    /// Lenient base64: accepts URL-safe alphabets, whitespace and missing padding
    /// (ani-cli tries GNU, BSD and openssl decoders for the same reason).
    static func base64Decode(_ string: String) -> Data? {
        var normalized = string
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.count % 4
        if remainder > 0 { normalized += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: normalized, options: .ignoreUnknownCharacters)
    }

    static func xor(_ data: Data, key: [UInt8] = embedKey) -> Data {
        guard !key.isEmpty else { return data }
        var output = Data(count: data.count)
        output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                for index in 0..<input.count {
                    out[index] = input[index] ^ key[index % key.count]
                }
            }
        }
        return output
    }

    /// `deobfuscate_blob` from ani-cli: base64 decode, then XOR with the repeating key.
    static func deobfuscate(_ blob: String) -> String? {
        guard let data = base64Decode(blob), !data.isEmpty else { return nil }
        let plain = String(decoding: xor(data), as: UTF8.self)
        return plain.isEmpty ? nil : plain
    }

    /// Inverse of `deobfuscate`, used by the tests to build fixtures.
    static func obfuscate(_ json: String) -> String {
        xor(Data(json.utf8)).base64EncodedString()
    }
}

/// Fast literal search over a page's UTF-8 bytes (`memmem`), for the hot paths where a regex
/// would rescan or backtrack: finding where each card or episode starts in a page of hundreds of
/// kilobytes, and reading simple attributes. Positions are byte offsets.
nonisolated struct ByteScanner {
    let bytes: [UInt8]
    var count: Int { bytes.count }

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    func contains(_ needle: String) -> Bool {
        find(needle, in: 0..<count) != nil
    }

    /// The first index at or after `index` that isn't ASCII whitespace.
    func skipSpaces(from index: Int) -> Int {
        var index = index
        while index < count, bytes[index] == 0x20 || bytes[index] == 0x0A || bytes[index] == 0x09 || bytes[index] == 0x0D {
            index += 1
        }
        return index
    }

    func starts(with prefix: String, at index: Int) -> Bool {
        let needle = Array(prefix.utf8)
        return index + needle.count <= count && bytes[index..<(index + needle.count)].elementsEqual(needle)
    }

    /// The text of a `"…"` value starting at `index` (just after the opening quote), and the
    /// index after the closing one.
    func quoted(at index: Int) -> (value: String, end: Int)? {
        guard let quote = find([UInt8(ascii: "\"")], in: index..<count) else { return nil }
        return (string(index..<quote), quote + 1)
    }

    /// `name="…"` written exactly at `index`.
    func attribute(named name: String, at index: Int) -> (value: String, end: Int)? {
        let prefix = name + "=\""
        guard starts(with: prefix, at: index) else { return nil }
        return quoted(at: index + prefix.utf8.count)
    }

    /// The whole number written at `index`, and where it ends.
    func digits(at index: Int) -> (value: Int, end: Int)? {
        var end = index
        while end < count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[end]) { end += 1 }
        guard end > index, end - index < 10, let value = Int(string(index..<end)) else { return nil }
        return (value, end)
    }

    /// The first occurrence of `needle` in `range`.
    func find(_ needle: [UInt8], in range: Range<Int>) -> Int? {
        guard !needle.isEmpty, range.count >= needle.count else { return nil }
        return bytes.withUnsafeBufferPointer { haystack -> Int? in
            needle.withUnsafeBufferPointer { pattern -> Int? in
                guard let base = haystack.baseAddress, let needleBase = pattern.baseAddress,
                      let found = memmem(base + range.lowerBound, range.count, needleBase, pattern.count)
                else { return nil }
                return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
            }
        }
    }

    func find(_ needle: String, in range: Range<Int>) -> Int? {
        find(Array(needle.utf8), in: range)
    }

    /// Every occurrence of `needle`, in order (not overlapping).
    func all(_ needle: [UInt8], in range: Range<Int>? = nil) -> [Int] {
        var found: [Int] = []
        var from = range?.lowerBound ?? 0
        let end = range?.upperBound ?? count
        while from < end, let index = find(needle, in: from..<end) {
            found.append(index)
            from = index + needle.count
        }
        return found
    }

    /// The value of `name="…"` (the first one in `range`), and where it ends.
    func attribute(_ name: String, in range: Range<Int>) -> (value: String, end: Int)? {
        let prefix = Array("\(name)=\"".utf8)
        guard let start = find(prefix, in: range) else { return nil }
        let valueStart = start + prefix.count
        guard let quote = find([UInt8(ascii: "\"")], in: valueStart..<range.upperBound) else { return nil }
        return (string(valueStart..<quote), quote + 1)
    }

    func string(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }
}
