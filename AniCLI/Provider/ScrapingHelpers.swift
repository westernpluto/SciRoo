import Foundation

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

    /// Decodes the HTML entities that appear in titles (named, decimal and hex).
    var htmlDecoded: String {
        guard contains("&") else { return self }
        let named: [Substring: String] = [
            "amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": "\u{00A0}",
        ]
        var result = ""
        result.reserveCapacity(utf8.count)
        var index = startIndex
        while index < endIndex {
            let character = self[index]
            guard character == "&",
                  let semicolon = self[index...].prefix(12).firstIndex(of: ";")
            else {
                result.append(character)
                index = self.index(after: index)
                continue
            }
            let entity = self[self.index(after: index)..<semicolon]
            var decoded: String?
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
            } else if entity.hasPrefix("#") {
                decoded = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
            } else {
                decoded = named[entity]
            }
            if let decoded {
                result += decoded
                index = self.index(after: semicolon)
            } else {
                result.append(character)
                index = self.index(after: index)
            }
        }
        return result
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
