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
        return styledFirst(full) + signs
    }

    /// The same track listed as ASS and as WebVTT: the ASS one, whose signs still have their
    /// places. (Another track, by its label, keeps its turn.)
    private static func styledFirst(_ tracks: [SubtitleTrack]) -> [SubtitleTrack] {
        guard let first = tracks.first, !isStyled(first),
              let twin = tracks.firstIndex(where: { isStyled($0) && $0.label.caseInsensitiveCompare(first.label) == .orderedSame })
        else { return tracks }
        var tracks = tracks
        tracks.insert(tracks.remove(at: twin), at: 0)
        return tracks
    }

    private static func isStyled(_ track: SubtitleTrack) -> Bool { ["ass", "ssa"].contains(track.url.pathExtension.lowercased()) }

    /// A track with few lines for its length (more than 12 seconds a line on average): signs
    /// and songs, not dialogue (which runs at a line every two or three seconds).
    static func isSparse(_ cues: [WebVTT.Cue]) -> Bool {
        guard let first = cues.first, let last = cues.last, cues.count > 1 else { return true }
        return (last.end - first.start) / Double(cues.count) > 12
    }

    /// What choosing found: the track and its cues, or (with none) why the last try failed.
    nonisolated struct Choice: Sendable {
        var track: SubtitleTrack?
        var cues: [WebVTT.Cue] = []
        var problem: String?
        /// The file as it came (a download keeps it, styling and all).
        var body = ""
    }

    /// Of the tracks to try (see `ranked`), the first that loads with dialogue in it; a sparse
    /// one only when nothing fuller loads. `load` reads a track.
    static func choose(_ tracks: [SubtitleTrack], tries: Int = 4,
                       load: (SubtitleTrack) async -> Fetched) async -> Choice {
        var best = Choice()
        var problem: String?
        for track in ranked(tracks).prefix(tries) {
            let fetched = await load(track)
            guard !fetched.cues.isEmpty else {
                problem = fetched.problem ?? problem
                continue
            }
            if !isSparse(fetched.cues) { return Choice(track: track, cues: fetched.cues, body: fetched.body) }
            if fetched.cues.count > best.cues.count { best = Choice(track: track, cues: fetched.cues, body: fetched.body) }
        }
        if best.track == nil { best.problem = problem ?? (tracks.isEmpty ? "none listed" : nil) }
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

    /// A subtitle file read: its cues, or why there are none.
    nonisolated struct Fetched: Sendable {
        var cues: [WebVTT.Cue]
        var problem: String?
        /// The file's text, as it came.
        var body = ""
    }

    /// Whether a subtitle file is ASS/SSA (else WebVTT or SRT).
    static func isASS(_ body: String) -> Bool {
        let head = body.prefix(4000).lowercased()
        return head.contains("[script info]") || head.contains("[events]") || body.contains("\nDialogue:")
    }

    /// Who to say is asking for a stream's subtitle file, tried in turn: the stream's own
    /// headers (its Referer and Origin: what its hosts check, and what ani-cli sends), its
    /// Referer alone, the source site's, no one.
    static func headerSets(for info: StreamInfo) -> [[String: String]] {
        let site = SiteAddress.current(for: info.source)
        var siteOrigin = "\(site.scheme ?? "https")://\(site.host() ?? "")"
        if let port = site.port { siteOrigin += ":\(port)" }
        var sets: [[String: String]] = [info.httpHeaders]
        if !info.referer.isEmpty { sets.append(["Referer": info.referer]) }
        sets.append(["Referer": site.absoluteString, "Origin": siteOrigin])
        sets.append([:])
        return sets
    }

    /// A stream's subtitle file (see `headerSets`).
    @concurrent
    static func load(_ url: URL, for info: StreamInfo) async -> Fetched {
        await load(url, asking: headerSets(for: info))
    }

    /// The file's cues, asking with each set of headers in turn until one is answered with
    /// something readable; else why not (its status, a browser check, not a subtitle file).
    @concurrent
    static func load(_ url: URL, asking headerSets: [[String: String]]) async -> Fetched {
        if url.isFileURL {
            let body = decode((try? Data(contentsOf: url)) ?? Data())
            let cues = parse(body)
            return Fetched(cues: cues, problem: cues.isEmpty ? "the saved file is empty" : nil, body: body)
        }
        let host = url.host() ?? "its host"
        var problem: String?
        var tried = Set<[String: String]>()
        for headers in headerSets where tried.insert(headers).inserted {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("text/vtt,text/x-ssa,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
            for (name, value) in headers where !value.isEmpty { request.setValue(value, forHTTPHeaderField: name) }
            RequestLog.shared.record(url)
            let data: Data, response: URLResponse
            do {
                (data, response) = try await SafariHTTPClient.shared.session.data(for: request)
            } catch where ProviderError.isCertificateProblem(error) {
                // whoever asks, the same page is in the way
                problem = "\(host) looks blocked on this network"
                break
            } catch {
                problem = "\(host) didn't answer"
                continue
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                problem = "HTTP \(status) from \(host)"
                continue
            }
            let text = decode(data)
            if ProviderHTTP.isCloudflareInterstitial(text) {
                problem = "\(host) asked for a browser check"
                continue
            }
            let cues = parse(text)
            if !cues.isEmpty { return Fetched(cues: cues, problem: nil, body: text) }
            let start = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)
            problem = start.isEmpty ? "an empty file from \(host)" : "not a subtitle file (“\(start)…”)"
        }
        return Fetched(cues: [], problem: problem)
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
        isASS(body) ? parseASS(body) : WebVTT.parse(body)
    }

    /// ASS/SSA, styles and positions kept (see `ASS`).
    static func parseASS(_ body: String) -> [WebVTT.Cue] { ASS.parse(body) }
}

/// A show's subtitle timing on a source, remembered: how much later than its file says (in
/// seconds; negative is earlier). For a file that's off from its video by a fixed amount.
nonisolated enum SubtitleTiming {
    /// One nudge from the menu.
    static let step = 0.25
    static let limit = 10.0
    private static let defaultsKey = "subtitleDelays"

    static func key(showID: String, source: Source) -> String { "\(showID)|\(source.rawValue)" }

    /// To the nearest twentieth of a second, within ten seconds either way.
    static func normalized(_ value: Double) -> Double {
        let rounded = (value * 20).rounded() / 20
        return min(max(rounded == 0 ? 0 : rounded, -limit), limit)
    }

    /// "on time", "0.25 s later", "1.5 s earlier".
    static func describe(_ delay: Double) -> String {
        guard delay != 0 else { return "on time" }
        let amount = abs(delay).formatted(.number.precision(.fractionLength(0...2)))
        return "\(amount) s \(delay > 0 ? "later" : "earlier")"
    }

    static func saved(showID: String, source: Source, in defaults: UserDefaults = .standard) -> Double {
        (defaults.dictionary(forKey: defaultsKey)?[key(showID: showID, source: source)] as? Double) ?? 0
    }

    static func save(_ delay: Double, showID: String, source: Source, in defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: defaultsKey) ?? [:]
        all[key(showID: showID, source: source)] = delay == 0 ? nil : delay
        defaults.set(all, forKey: defaultsKey)
    }
}
