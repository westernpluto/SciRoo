import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLRequest on Linux
#endif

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
        if url.isFileURL { return parse(decode((try? Data(contentsOf: url)) ?? Data())) }
        var tried = Set<String>()
        for referer in referers where tried.insert(referer ?? "").inserted {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("text/vtt,text/x-ssa,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
            if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
            RequestLog.shared.record(url)
            guard let (data, response) = try? await SafariHTTPClient.shared.session.data(for: request),
                  let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
            else { continue }
            let cues = parse(decode(data))
            if !cues.isEmpty { return cues }
        }
        return []
    }

    /// A subtitle file's text: UTF-8 (with or without its byte-order mark), UTF-16 either way
    /// round (ASS files often are), else Windows-1252.
    static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16LittleEndian).map { String($0.drop { $0 == "\u{FEFF}" }) } ?? "" }
        if bytes.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16BigEndian).map { String($0.drop { $0 == "\u{FEFF}" }) } ?? "" }
        // UTF-16 without a mark: every other byte of plain text is zero
        let sample = [UInt8](data.prefix(400))
        if sample.count >= 8 {
            let evenZeros = stride(from: 0, to: sample.count, by: 2).filter { sample[$0] == 0 }.count
            let oddZeros = stride(from: 1, to: sample.count, by: 2).filter { sample[$0] == 0 }.count
            if oddZeros > sample.count / 4, let text = String(data: data, encoding: .utf16LittleEndian) { return text }
            if evenZeros > sample.count / 4, let text = String(data: data, encoding: .utf16BigEndian) { return text }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// WebVTT and SRT (timing lines with `-->`), or ASS/SSA (`Dialogue:` lines).
    static func parse(_ body: String) -> [WebVTT.Cue] {
        let head = body.prefix(4000).lowercased()
        if head.contains("[script info]") || head.contains("[events]") || body.contains("\nDialogue:") { return parseASS(body) }
        return WebVTT.parse(body)
    }

    /// ASS/SSA, styles and positions kept (see `ASS`).
    static func parseASS(_ body: String) -> [WebVTT.Cue] { ASS.parse(body) }
}
