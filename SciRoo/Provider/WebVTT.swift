import Foundation

/// WebVTT parser for the external subtitle tracks the embed player lists.
/// AVPlayer can't attach a side-loaded .vtt to an HLS stream, so the player draws cues itself.
nonisolated enum WebVTT {
    nonisolated struct Cue: Hashable, Sendable {
        let start: Double
        let end: Double
        let text: String
    }

    static func parse(_ source: String) -> [Cue] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        var cues: [Cue] = []

        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = timestamp(timing[0]),
                  let end = timestamp(timing[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""),
                  end > start
            else { continue }

            let text = lines[(timingIndex + 1)...]
                .map(cleanLine)
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            guard !text.isEmpty else { continue }
            cues.append(Cue(start: start, end: end, text: text))
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// `hh:mm:ss.ttt` or `mm:ss.ttt` (a comma is accepted as the decimal separator, as in SRT).
    static func timestamp(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// Strips cue markup (`<i>`, `<c.yellow>`, `<v Speaker>`, `<00:01.000>`) and decodes entities.
    private static func cleanLine(_ line: String) -> String {
        var output = ""
        var insideTag = false
        for character in line {
            if character == "<" { insideTag = true; continue }
            if character == ">" && insideTag { insideTag = false; continue }
            if !insideTag { output.append(character) }
        }
        return output.htmlDecoded.trimmingCharacters(in: .whitespaces)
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
