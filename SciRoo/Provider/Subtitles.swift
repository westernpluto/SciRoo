import Foundation

/// Which subtitle track to show, and loading it so that it shows. A track can be listed and
/// still show nothing: its host turns away the stream's referer, it's ASS rather than WebVTT, or
/// it's the signs and songs only (the English track of a dub copy, which a source can hand out
/// as its sub: Sasaki and Peeps Season 2, 2026-12-10). So the English tracks are tried in turn,
/// a full one before signs, until one loads with dialogue in it.
nonisolated enum Subtitles {
    // MARK: Choosing

    static func isEnglish(_ track: SubtitleTrack) -> Bool {
        let label = track.label.lowercased()
        let words = Set(label.split(whereSeparator: { !$0.isLetter }).map(String.init))
        return label.contains("english") || !words.isDisjoint(with: ["en", "eng"])
    }

    /// Signs and songs, forced subtitles: what a dub carries, a few lines a scene.
    static func isSignsOnly(_ track: SubtitleTrack) -> Bool {
        let label = track.label.lowercased()
        return ["sign", "song", "forced", "s&s", "karaoke"].contains { label.contains($0) }
    }

    /// The tracks to try, in order: English ones that aren't signs only (the stream's default
    /// first), then English signs, then (with no English at all) the default and the rest.
    static func ranked(_ tracks: [SubtitleTrack]) -> [SubtitleTrack] {
        func order(_ a: SubtitleTrack, _ b: SubtitleTrack) -> Bool { a.isDefault && !b.isDefault }
        let english = tracks.filter(isEnglish)
        if english.isEmpty { return tracks.sorted(by: order) }
        let full = english.filter { !isSignsOnly($0) }.sorted(by: order)
        let signs = english.filter(isSignsOnly).sorted(by: order)
        return full + signs
    }

    /// A track with few lines for its length (more than 12 seconds a line on average): signs
    /// and songs, not dialogue (which runs at a line every two or three seconds).
    static func isSparse(_ cues: [WebVTT.Cue]) -> Bool {
        guard let first = cues.first, let last = cues.last, cues.count > 1 else { return true }
        return (last.end - first.start) / Double(cues.count) > 12
    }

    /// Of the tracks to try (see `ranked`), the first that loads with dialogue in it; a sparse
    /// one only when nothing fuller loads. `load` reads a track (empty: it didn't load).
    static func choose(_ tracks: [SubtitleTrack], tries: Int = 4,
                       load: (SubtitleTrack) async -> [WebVTT.Cue]) async -> (track: SubtitleTrack, cues: [WebVTT.Cue])? {
        var best: (track: SubtitleTrack, cues: [WebVTT.Cue])?
        for track in ranked(tracks).prefix(tries) {
            let cues = await load(track)
            guard !cues.isEmpty else { continue }
            if !isSparse(cues) { return (track, cues) }
            if cues.count > best?.cues.count ?? 0 { best = (track, cues) }
        }
        return best
    }

    /// Cues written back as WebVTT (a download's subtitles, whatever the format they came in).
    static func webVTT(_ cues: [WebVTT.Cue]) -> String {
        func time(_ seconds: Double) -> String {
            let millis = Int((seconds * 1000).rounded())
            return String(format: "%02d:%02d:%02d.%03d", millis / 3_600_000, millis / 60_000 % 60, millis / 1000 % 60, millis % 1000)
        }
        return "WEBVTT\n\n" + cues.map { "\(time($0.start)) --> \(time($0.end))\n\($0.text)" }.joined(separator: "\n\n") + "\n"
    }

    // MARK: Loading

    /// The track's cues, asking with each referer in turn (the stream's, the source site's,
    /// none) until one is answered with something readable. Empty when none is.
    @concurrent
    static func load(_ url: URL, referers: [String?]) async -> [WebVTT.Cue] {
        if url.isFileURL { return parse((try? String(contentsOf: url, encoding: .utf8)) ?? "") }
        var tried = Set<String>()
        for referer in referers where tried.insert(referer ?? "").inserted {
            guard let (body, status, _) = try? await SafariHTTPClient.shared.fetch(url, referer: referer, accept: "text/vtt,*/*;q=0.8"),
                  (200..<300).contains(status)
            else { continue }
            let cues = parse(body)
            if !cues.isEmpty { return cues }
        }
        return []
    }

    /// WebVTT and SRT (timing lines with `-->`), or ASS/SSA (`Dialogue:` lines).
    static func parse(_ body: String) -> [WebVTT.Cue] {
        if body.contains("[Events]") || body.contains("\nDialogue:") { return parseASS(body) }
        return WebVTT.parse(body)
    }

    /// ASS/SSA: each `Dialogue:` line by its `Format:` (start, end, then the text after the
    /// last of its commas), styling tags dropped, `\N` a line break, vector drawings skipped.
    static func parseASS(_ body: String) -> [WebVTT.Cue] {
        var fields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var cues: [WebVTT.Cue] = []
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Format:") {
                let named = line.dropFirst("Format:".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if named.contains("text") { fields = named }
                continue
            }
            guard line.hasPrefix("Dialogue:") else { continue }
            let values = line.dropFirst("Dialogue:".count).split(separator: ",", maxSplits: fields.count - 1,
                                                                   omittingEmptySubsequences: false)
            guard values.count == fields.count,
                  let startIndex = fields.firstIndex(of: "start"), let endIndex = fields.firstIndex(of: "end"),
                  let textIndex = fields.firstIndex(of: "text"),
                  let start = assTime(values[startIndex]), let end = assTime(values[endIndex]), end > start
            else { continue }
            var text = String(values[textIndex])
            if text.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { continue } // a drawing
            text = text.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { cues.append(WebVTT.Cue(start: start, end: end, text: text)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// `0:01:02.34` (hours, minutes, seconds and hundredths).
    private static func assTime<S: StringProtocol>(_ value: S) -> Double? {
        let parts = value.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 3, let hours = Double(parts[0]), let minutes = Double(parts[1]),
              let seconds = Double(parts[2])
        else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}
