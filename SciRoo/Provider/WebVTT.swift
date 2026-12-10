import Foundation

/// WebVTT parser for the external subtitle tracks the embed player lists.
/// AVPlayer can't attach a side-loaded .vtt to an HLS stream, so the player draws cues itself.
nonisolated enum WebVTT {
    nonisolated struct Cue: Hashable, Sendable {
        let start: Double
        let end: Double
        let text: String
        /// How it's placed and drawn: an ASS line's style; the standard look for WebVTT and SRT.
        var look: SubtitleLook = .standard
    }

    /// One pass over the lines: a cue is its timing line and the text lines after it, up to a
    /// blank line; lines before the timing (cue ids, headers) are skipped.
    static func parse(_ source: String) -> [Cue] {
        var cues: [Cue] = []
        var timing: (start: Double, end: Double)?
        var skipping = false // a block whose timing line didn't parse
        var text: [String] = []

        func finish() {
            if let timing, !text.isEmpty {
                cues.append(Cue(start: timing.start, end: timing.end, text: text.joined(separator: "\n")))
            }
            timing = nil
            skipping = false
            text.removeAll(keepingCapacity: true)
        }

        for line in lines(of: source) {
            if line.isEmpty {
                finish()
            } else if skipping {
                continue
            } else if timing == nil {
                guard line.contains("-->") else { continue }
                if let parsed = timingRange(line) { timing = parsed } else { skipping = true }
            } else {
                let cleaned = cleanLine(line)
                if !cleaned.isEmpty { text.append(cleaned) }
            }
        }
        finish()
        return cues.sorted { $0.start < $1.start }
    }

    /// The lines, with `\r\n`, `\r` and `\n` all ending one, and any byte-order mark dropped.
    private static func lines(of source: String) -> [String] {
        var lines: [String] = []
        var current: [UInt8] = []
        var previousWasCR = false
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let bytes = Array(source.utf8)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0xEF, index + 2 < bytes.count, bytes[(index)...(index + 2)].elementsEqual(bom) {
                index += 3
                continue
            }
            if byte == 0x0A {
                if !previousWasCR { lines.append(String(decoding: current, as: UTF8.self)); current.removeAll(keepingCapacity: true) }
                previousWasCR = false
            } else if byte == 0x0D {
                lines.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
                previousWasCR = true
            } else {
                current.append(byte)
                previousWasCR = false
            }
            index += 1
        }
        if !current.isEmpty { lines.append(String(decoding: current, as: UTF8.self)) }
        return lines
    }

    /// `00:01:02.500 --> 00:01:04.000 align:start` → (62.5, 64); nil unless it runs forwards.
    private static func timingRange(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
              let start = timestamp(parts[0]),
              let end = timestamp(String(parts[1].drop(while: \.isWhitespace).prefix(while: { $0 != " " }))),
              end > start
        else { return nil }
        return (start, end)
    }

    /// `hh:mm:ss.ttt` or `mm:ss.ttt` (a comma is accepted as the decimal separator, as in SRT).
    static func timestamp(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            let value = part.contains(",") ? Double(part.replacingOccurrences(of: ",", with: ".")) : Double(part)
            guard let value else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// Strips cue markup (`<i>`, `<c.yellow>`, `<v Speaker>`, `<00:01.000>`) and decodes entities.
    private static func cleanLine(_ line: String) -> String {
        var output = String.UnicodeScalarView()
        var insideTag = false
        for scalar in line.unicodeScalars {
            if scalar == "<" { insideTag = true; continue }
            if scalar == ">" && insideTag { insideTag = false; continue }
            if !insideTag { output.append(scalar) }
        }
        return String(output).htmlDecoded.trimmingCharacters(in: .whitespaces)
    }

    /// Every cue visible at `time` (cues are sorted by start), drawn in order: by layer, then
    /// by start.
    static func active(at time: Double, in cues: [Cue]) -> [Cue] {
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        var active: [Cue] = []
        var index = low - 1
        // a sign can stay up a while, but not minutes: stop looking well before that
        while index >= 0, time - cues[index].start < 120 {
            if cues[index].end > time { active.append(cues[index]) }
            index -= 1
        }
        return active.reversed().sorted { ($0.look.layer, $0.start) < ($1.look.layer, $1.start) }
    }

    /// Text of every cue visible at `time` (cues are sorted by start).
    static func text(at time: Double, in cues: [Cue]) -> String? {
        // Binary search for the first cue starting after `time`, then look back.
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        var active: [String] = []
        var index = low - 1
        // Cues rarely last longer than ~10 s; stop scanning once we're well past that.
        while index >= 0, time - cues[index].start < 30 {
            if cues[index].end > time { active.append(cues[index].text) }
            index -= 1
        }
        return active.isEmpty ? nil : active.reversed().joined(separator: "\n")
    }

    @concurrent
    static func load(_ url: URL, referer: String?) async throws -> [Cue] {
        // a downloaded episode's subtitles are a file next to it
        if url.isFileURL { return parse(try String(contentsOf: url, encoding: .utf8)) }
        let (body, status, _) = try await SafariHTTPClient.shared.fetch(url, referer: referer, accept: "text/vtt,*/*;q=0.8")
        guard (200..<300).contains(status) else { throw ProviderError.http(status) }
        return parse(body)
    }
}
