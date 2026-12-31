import Foundation

/// SciRoo's subtitles as a track of the stream itself, for where only the video goes: iOS's
/// picture-in-picture window shows what the player draws and nothing the app draws over it. The
/// stream's master playlist gets one more set of subtitles (off, and never chosen by itself),
/// whose lines SciRoo writes as they're asked for (see `LocalStreamServer`).
nonisolated enum SubtitleTrackFile {
    /// The track in several copies: a player keeps what it's read of one, so when the lines change
    /// (another track, other timing) the next is used.
    static let copies = 6
    /// Each copy's language, which is what the player tells them apart by: nobody's (ISO 639 keeps
    /// qaa–qtz free), so nothing takes one for the stream's own English.
    static func language(_ copy: Int) -> String { "qs" + String(UnicodeScalar(UInt8(97 + copy))) }

    /// A stream's playlist with the track added: every address made absolute, as it's served from
    /// elsewhere now. A stream with a single quality has no master playlist: it gets one.
    static func master(_ text: String, url: URL, track: (Int) -> URL) -> String {
        let whole = DisguisedSegments.rewrite(text, url: url) { address, _ in address }
        var lines = whole.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) else {
            return ["#EXTM3U", media(group: "sciroo", track: track), "#EXT-X-STREAM-INF:BANDWIDTH=3000000,SUBTITLES=\"sciroo\"", url.absoluteString]
                .joined(separator: "\n") + "\n"
        }
        // a variant has one set of subtitles: those with one of their own get it added to that
        var groups: Set<String> = []
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            var attributes = HLSAttributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            let group = attributes["SUBTITLES"] ?? "sciroo"
            attributes["SUBTITLES"] = group
            groups.insert(group)
            lines[index] = "#EXT-X-STREAM-INF:" + attributes.text
        }
        let first = lines.firstIndex { $0.hasPrefix("#EXT-X-STREAM-INF") || $0.hasPrefix("#EXT-X-MEDIA") } ?? 1
        lines.insert(contentsOf: groups.sorted().map { media(group: $0, track: track) }, at: first)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func media(group: String, track: (Int) -> URL) -> String {
        (0..<copies).map { copy in
            "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"\(group)\",NAME=\"SciRoo \(copy + 1)\",LANGUAGE=\"\(language(copy))\",DEFAULT=NO,AUTOSELECT=NO,FORCED=NO,URI=\"\(track(copy).absoluteString)\""
        }.joined(separator: "\n")
    }

    /// The track's own playlist: one file for the whole episode.
    static func playlist(file: String, seconds: Double) -> String {
        let length = max(seconds, 1)
        return """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:\(Int(length.rounded(.up)))
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:\(String(format: "%.3f", length)),
        \(file)
        #EXT-X-ENDLIST

        """
    }

    /// The lines as WebVTT. `clock`: what the stream's own clock (90,000 a second) says at the
    /// episode's start, which many a stream doesn't begin at zero.
    static func file(_ cues: [WebVTT.Cue], delay: Double, clock: Int64) -> String {
        var text = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:\(max(clock, 0) % (1 << 33)),LOCAL:00:00:00.000\n\n"
        for cue in spoken(cues) {
            let start = max(cue.start + delay, 0), end = cue.end + delay
            guard end > start + 0.05 else { continue }
            let words = cue.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !words.isEmpty else { continue }
            let written = cue.look.italic ? words.map { "<i>\($0)</i>" } : words
            text += "\(time(start)) --> \(time(end))\n\(written.joined(separator: "\n"))\n\n"
        }
        return text
    }

    /// What's said, not the signs: a sign set over the thing it translates means nothing in a small
    /// window's one place for words. All of it when there's nothing else.
    static func spoken(_ cues: [WebVTT.Cue]) -> [WebVTT.Cue] {
        let said = cues.filter { $0.look.position == nil && $0.look.move == nil && !$0.look.isCrowded }
        var seen: Set<String> = []
        // (a line drawn in layers is in the file once for each)
        return (said.count * 5 >= cues.count ? said : cues)
            .filter { seen.insert("\(Int(($0.start * 20).rounded()))|\($0.text)").inserted }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    private static func time(_ seconds: Double) -> String {
        let thousandths = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", thousandths / 3_600_000, thousandths / 60_000 % 60, thousandths / 1000 % 60, thousandths % 1000)
    }
}

/// What a stream's clock says at its first picture or sound, read from the start of its first segment.
nonisolated enum StreamClock {
    /// The first segment of a media playlist, and the piece that goes before it (fMP4's).
    static func firstSegment(_ playlist: String, url: URL) -> (segment: URL, range: ClosedRange<Int>?, header: URL?)? {
        var header: URL?, length: String?
        for raw in playlist.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP:") {
                header = HLSAttributes(String(line.dropFirst("#EXT-X-MAP:".count)))["URI"].flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                length = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if !line.isEmpty, !line.hasPrefix("#") {
                guard let segment = URL(string: line, relativeTo: url)?.absoluteURL else { return nil }
                let parts = length?.split(separator: "@").compactMap { Int($0) } ?? []
                let from = parts.count > 1 ? parts[1] : 0
                return (segment, parts.isEmpty ? nil : from...(from + parts[0] - 1), header)
            }
        }
        return nil
    }

    /// In ticks of 90,000 a second; nil when it can't be told (an encrypted segment, say).
    static func start(of segment: Data, header: Data?) -> Int64? {
        let packets = TransportStream.cleaned(segment)
        if packets.first == 0x47 { return transportStream([UInt8](packets.prefix(400_000))) }
        return fragment([UInt8](segment), header: header.map { [UInt8]($0) } ?? [UInt8](segment))
    }

    /// The earliest timestamp among each stream's first few.
    private static func transportStream(_ bytes: [UInt8]) -> Int64? {
        var firsts: [Int: Int64] = [:], counts: [Int: Int] = [:]
        for base in stride(from: 0, to: bytes.count - TransportStream.packetSize + 1, by: TransportStream.packetSize) {
            guard bytes[base] == 0x47, bytes[base + 1] & 0x40 != 0 else { continue }
            let pid = Int(bytes[base + 1] & 0x1F) << 8 | Int(bytes[base + 2]), control = bytes[base + 3] >> 4 & 0x3
            guard control & 1 == 1, counts[pid, default: 0] < 8 else { continue }
            let at = base + 4 + (control == 3 ? 1 + Int(bytes[base + 4]) : 0), end = base + TransportStream.packetSize
            guard at + 14 <= end, bytes[at] == 0, bytes[at + 1] == 0, bytes[at + 2] == 1,
                  bytes[at + 3] >= 0xC0 && bytes[at + 3] <= 0xEF || bytes[at + 3] == 0xBD, // sound, picture, or Dolby
                  bytes[at + 7] & 0x80 != 0 else { continue }
            let p = bytes[(at + 9)..<(at + 14)].map(Int64.init)
            let stamp = (p[0] >> 1 & 0x7) << 30 | p[1] << 22 | (p[2] >> 1) << 15 | p[3] << 7 | p[4] >> 1
            firsts[pid] = min(firsts[pid] ?? stamp, stamp)
            counts[pid, default: 0] += 1
        }
        return firsts.values.min()
    }

    /// fMP4: the first fragment's decode time, in its track's own units, whichever track is first.
    private static func fragment(_ bytes: [UInt8], header: [UInt8]) -> Int64? {
        var scales: [Int: Int64] = [:]
        for track in boxes("trak", in: boxes("moov", in: [header[...]])) {
            guard let head = boxes("tkhd", in: [track]).first, let media = boxes("mdhd", in: boxes("mdia", in: [track])).first else { continue }
            let id = head.first == 1 ? number(head, 20, 4) : number(head, 12, 4)
            let scale = media.first == 1 ? number(media, 20, 4) : number(media, 12, 4)
            if let id, let scale, scale > 0 { scales[Int(id)] = scale }
        }
        let times = boxes("traf", in: boxes("moof", in: [bytes[...]]).prefix(1).map { $0 }).compactMap { track -> Double? in
            guard let head = boxes("tfhd", in: [track]).first, let time = boxes("tfdt", in: [track]).first, let id = number(head, 4, 4),
                  let scale = scales[Int(id)], let start = time.first == 1 ? number(time, 4, 8) : number(time, 4, 4) else { return nil }
            return Double(start) / Double(scale)
        }
        return times.min().map { Int64(($0 * 90_000).rounded()) }
    }

    private static func number(_ box: ArraySlice<UInt8>, _ offset: Int, _ count: Int) -> Int64? {
        guard box.count >= offset + count else { return nil }
        return box[(box.startIndex + offset)..<(box.startIndex + offset + count)].reduce(0) { $0 << 8 | Int64($1) }
    }

    /// The insides of every box of a kind directly in these.
    private static func boxes(_ kind: String, in parents: [ArraySlice<UInt8>]) -> [ArraySlice<UInt8>] {
        let kind = Array(kind.utf8)
        return parents.flatMap { parent -> [ArraySlice<UInt8>] in
            var found: [ArraySlice<UInt8>] = [], at = parent.startIndex
            while at + 8 <= parent.endIndex {
                var size = Int(number(parent[at...], 0, 4) ?? 0), head = 8
                if size == 1 { size = Int(number(parent[at...], 8, 8) ?? 0); head = 16 }
                if size == 0 { size = parent.endIndex - at }
                guard size >= head else { break }
                if Array(parent[(at + 4)..<(at + 8)]) == kind { found.append(parent[(at + head)..<min(at + size, parent.endIndex)]) }
                at += size
            }
            return found
        }
    }
}
