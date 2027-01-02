import Foundation

/// An HLS stream planned for downloading as plain files: the quality and audio to keep, every
/// file to fetch (segments, their keys and init sections) and the playlists rewritten to point
/// at the local copies, so the episode plays offline through `LocalStreamServer`.
///
/// Pure (no I/O): `HLSDownloader` fetches the playlists and hands their text here.
nonisolated struct HLSDownloadPlan: Codable, Sendable, Equatable {
    /// One file to fetch.
    nonisolated struct Part: Codable, Sendable, Equatable {
        var url: URL
        /// Its name in the download's folder.
        var file: String
        /// Only these bytes of `url` (`#EXT-X-BYTERANGE`), saved as a file of their own.
        var range: ByteRange?
        /// Seconds of the episode it holds (0 for keys and init sections).
        var duration: Double
        var done = false
        var bytes: Int64 = 0
    }

    nonisolated struct ByteRange: Codable, Sendable, Hashable {
        var length: Int64
        var offset: Int64
        /// The `Range` header asking for it.
        var header: String { "bytes=\(offset)-\(offset + max(length, 1) - 1)" }
    }

    nonisolated enum Problem: Error, Equatable, Sendable {
        case notAPlaylist
        case noSegments
        /// FairPlay or SAMPLE-AES: only the stream's own player can decrypt it.
        case protected

        var message: String {
            switch self {
            case .notAPlaylist: "The stream's address didn't give a playlist."
            case .noSegments: "The stream's playlist lists no video."
            case .protected: "This stream is copy-protected, so it can't be downloaded."
            }
        }
    }

    /// The playlist the player opens.
    var entry: String
    /// The playlists to write, by file name.
    var playlists: [String: String]
    /// Everything to fetch, roughly in playing order (video and audio side by side).
    var parts: [Part]

    var isComplete: Bool { parts.allSatisfy(\.done) }
    var bytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }

    /// How far it's got, by the playing time downloaded (keys and init sections count a little).
    var fraction: Double {
        let weights = parts.map { max($0.duration, 0.05) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return 0 }
        return zip(parts, weights).reduce(0) { $0 + ($1.0.done ? $1.1 : 0) } / total
    }

    /// The bytes it'll come to, estimated from what's done so far (nil until there's enough to go on).
    var estimatedBytes: Int64? {
        let done = parts.filter { $0.done && $0.duration > 0 }
        let seconds = done.reduce(0) { $0 + $1.duration }, total = parts.reduce(0) { $0 + $1.duration }
        guard seconds >= 20, total > 0 else { return nil }
        let rate = Double(done.reduce(0) { $0 + $1.bytes }) / seconds
        return Int64(rate * total) + parts.filter { $0.duration == 0 }.reduce(0) { $0 + $1.bytes }
    }

    /// Carries over what an earlier attempt already fetched, when the stream's the same one
    /// (the same files, in the same places, perhaps at freshly signed addresses).
    mutating func resume(from old: HLSDownloadPlan) {
        guard old.parts.count == parts.count, zip(old.parts, parts).allSatisfy({
            $0.file == $1.file && $0.range == $1.range && abs($0.duration - $1.duration) < 0.01
        }) else { return }
        for index in parts.indices where old.parts[index].done {
            parts[index].done = true
            parts[index].bytes = old.parts[index].bytes
        }
    }

    // MARK: Choosing what to keep

    /// What to fetch next, from the stream's first playlist: a master's chosen quality and
    /// audio, or the playlist itself when it's already a media playlist.
    nonisolated struct Choice: Sendable, Equatable {
        var video: URL
        /// A separate audio playlist (a rendition), when the chosen audio isn't in the video.
        var audio: URL?
        /// The master to write (nil: the video playlist is played directly).
        var master: String?
    }

    /// The quality at or under `preferredHeight` (0: the best), and the mode's audio (Sub: the
    /// Japanese, Dub: the English) among the renditions it may use.
    static func choose(_ text: String, url: URL, preferredHeight: Int, mode: AudioMode) throws -> Choice {
        guard text.hasPrefix("#EXTM3U") || text.contains("#EXTINF") || text.contains("#EXT-X-STREAM-INF") else {
            throw Problem.notAPlaylist
        }
        guard text.contains("#EXT-X-STREAM-INF") else { return Choice(video: url, audio: nil, master: nil) }

        var variants: [(attributes: HLSAttributes, url: URL)] = []
        var renditions: [HLSAttributes] = []
        var header: [String] = []
        var pending: HLSAttributes?
        for line in lines(text) {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = HLSAttributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                renditions.append(HLSAttributes(String(line.dropFirst("#EXT-X-MEDIA:".count))))
            } else if line.hasPrefix("#EXT-X-VERSION:") || line == "#EXT-X-INDEPENDENT-SEGMENTS" {
                header.append(line)
            } else if !line.hasPrefix("#"), let attributes = pending {
                pending = nil
                if let address = URL(string: line, relativeTo: url)?.absoluteURL { variants.append((attributes, address)) }
            }
        }
        guard !variants.isEmpty else { throw Problem.notAPlaylist }

        // the quality: the best at or under the preference (else the lowest), the highest bandwidth of that height
        func height(_ attributes: HLSAttributes) -> Int {
            Int(attributes["RESOLUTION"]?.lowercased().split(separator: "x").last ?? "") ?? 0
        }
        func bandwidth(_ attributes: HLSAttributes) -> Int { Int(attributes["BANDWIDTH"] ?? "") ?? 0 }
        let ranked = variants.sorted { (height($0.attributes), bandwidth($0.attributes)) > (height($1.attributes), bandwidth($1.attributes)) }
        let chosen = preferredHeight > 0
            ? ranked.first { height($0.attributes) > 0 && height($0.attributes) <= preferredHeight } ?? ranked.last!
            : ranked[0]

        // the audio: among its group's renditions, the mode's language, else the default one
        var audio: URL?
        var audioLine: String?
        var attributes = chosen.attributes
        if let group = attributes["AUDIO"] {
            let options = renditions.filter { $0["TYPE"]?.uppercased() == "AUDIO" && $0["GROUP-ID"] == group }
            let tracks = options.map {
                AudioLanguage.Track(language: $0["LANGUAGE"], name: $0["NAME"], isDefault: $0["DEFAULT"]?.uppercased() == "YES")
            }
            let index = AudioLanguage.pick(tracks, for: mode) ?? options.firstIndex { $0["DEFAULT"]?.uppercased() == "YES" } ?? 0
            if options.indices.contains(index), let uri = options[index]["URI"],
               let address = URL(string: uri, relativeTo: url)?.absoluteURL {
                audio = address
                var rendition = options[index]
                rendition["DEFAULT"] = "YES"
                rendition["AUTOSELECT"] = "YES"
                rendition["URI"] = "audio.m3u8"
                audioLine = "#EXT-X-MEDIA:" + rendition.text
            } else {
                // the chosen audio's inside the video
                attributes.remove("AUDIO")
            }
        }
        // subtitles and captions are saved apart (and drawn by SciRoo)
        attributes.remove("SUBTITLES")
        attributes.remove("CLOSED-CAPTIONS")
        let master = (["#EXTM3U"] + header + [audioLine].compactMap { $0 }
                      + ["#EXT-X-STREAM-INF:" + attributes.text, "video.m3u8"]).joined(separator: "\n") + "\n"
        return Choice(video: chosen.url, audio: audio, master: master)
    }

    // MARK: Media playlists

    /// A media playlist with every address made local: its segments, keys and init sections
    /// as parts named `prefix`…, and its text to save.
    static func media(_ text: String, url: URL, prefix: String) throws -> (playlist: String, parts: [Part]) {
        guard text.hasPrefix("#EXTM3U") || text.contains("#EXTINF") else { throw Problem.notAPlaylist }
        var output: [String] = []
        var parts: [Part] = []
        var keys: [URL: String] = [:]
        var maps: [String: String] = [:]
        var duration: Double?
        /// An `#EXT-X-BYTERANGE` waiting for its segment.
        var pendingRange: String?
        /// Where the next range of each address starts, when a range gives no offset.
        var nextOffset: [URL: Int64] = [:]
        var hasEnd = false
        var segments = 0
        var mapped = false

        func address(_ uri: String) -> URL? { URL(string: uri, relativeTo: url)?.absoluteURL }
        func parseRange(_ value: String, for address: URL?) -> ByteRange? {
            let pieces = value.split(separator: "@")
            guard let length = Int64(pieces[0].trimmingCharacters(in: .whitespaces)) else { return nil }
            let offset = pieces.count > 1 ? Int64(pieces[1].trimmingCharacters(in: .whitespaces)) : address.flatMap { nextOffset[$0] }
            return ByteRange(length: length, offset: offset ?? 0)
        }

        for line in lines(text) {
            if line.hasPrefix("#EXTINF:") {
                let value = line.dropFirst("#EXTINF:".count).split(separator: ",", maxSplits: 1).first ?? ""
                duration = Double(value.trimmingCharacters(in: .whitespaces)) ?? 0
                output.append(line)
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                // applied to the segment's own file below: the local copy is just those bytes
                pendingRange = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if line.hasPrefix("#EXT-X-KEY:") {
                var attributes = HLSAttributes(String(line.dropFirst("#EXT-X-KEY:".count)))
                let method = attributes["METHOD"]?.uppercased() ?? "NONE"
                if method == "NONE" {
                    output.append(line)
                } else if method == "AES-128" {
                    guard let uri = attributes["URI"], let keyURL = address(uri) else { throw Problem.notAPlaylist }
                    let file = keys[keyURL] ?? "\(prefix)-key\(keys.count).key"
                    if keys[keyURL] == nil {
                        keys[keyURL] = file
                        parts.append(Part(url: keyURL, file: file, range: nil, duration: 0))
                    }
                    attributes["URI"] = file
                    output.append("#EXT-X-KEY:" + attributes.text)
                } else {
                    throw Problem.protected
                }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                var attributes = HLSAttributes(String(line.dropFirst("#EXT-X-MAP:".count)))
                guard let uri = attributes["URI"], let mapURL = address(uri) else { throw Problem.notAPlaylist }
                let mapRange = attributes["BYTERANGE"].flatMap { parseRange($0, for: nil) }
                let identity = mapURL.absoluteString + (mapRange.map { "#\($0.offset)-\($0.length)" } ?? "")
                let file = maps[identity] ?? "\(prefix)-init\(maps.count).\(extensionFor(mapURL, fallback: "mp4"))"
                if maps[identity] == nil {
                    maps[identity] = file
                    parts.append(Part(url: mapURL, file: file, range: mapRange, duration: 0))
                }
                attributes["URI"] = file
                attributes.remove("BYTERANGE")
                output.append("#EXT-X-MAP:" + attributes.text)
                mapped = true
            } else if line == "#EXT-X-ENDLIST" {
                hasEnd = true
                output.append(line)
            } else if line.hasPrefix("#") {
                // tags pointing elsewhere (low-latency parts, steering, other renditions) go
                if ignoredTags.contains(where: { line.hasPrefix($0) }) { continue }
                output.append(line)
            } else {
                guard let segmentURL = address(line) else { continue }
                var segmentRange: ByteRange?
                if let text = pendingRange {
                    segmentRange = parseRange(text, for: segmentURL)
                    if let found = segmentRange { nextOffset[segmentURL] = found.offset + found.length }
                    pendingRange = nil
                }
                segments += 1
                let file = String(format: "%@%05d.%@", prefix, segments, extensionFor(segmentURL, fallback: mapped ? "m4s" : "ts"))
                parts.append(Part(url: segmentURL, file: file, range: segmentRange, duration: duration ?? 0))
                output.append(file)
                duration = nil
            }
        }
        guard segments > 0 else { throw Problem.noSegments }
        // a finished copy, whatever the server's playlist said (some leave the end mark out)
        if !hasEnd { output.append("#EXT-X-ENDLIST") }
        return (output.joined(separator: "\n") + "\n", parts)
    }

    /// The whole plan: the master's choice and its media playlists' text.
    static func plan(choice: Choice, video: String, audio: String?) throws -> HLSDownloadPlan {
        let videoPart = try media(video, url: choice.video, prefix: "v")
        var playlists = ["video.m3u8": videoPart.playlist]
        var parts = videoPart.parts
        if let audioURL = choice.audio, let audio {
            let audioPart = try media(audio, url: audioURL, prefix: "a")
            playlists["audio.m3u8"] = audioPart.playlist
            parts = interleave(videoPart.parts, audioPart.parts)
        }
        var entry = "video.m3u8"
        if let master = choice.master {
            playlists["index.m3u8"] = master
            entry = "index.m3u8"
        }
        return HLSDownloadPlan(entry: entry, playlists: playlists, parts: parts)
    }

    /// Video and audio side by side by playing time, so the start of the episode comes first.
    static func interleave(_ first: [Part], _ second: [Part]) -> [Part] {
        func timed(_ parts: [Part]) -> [(time: Double, part: Part)] {
            var clock = 0.0
            return parts.map { part in
                defer { clock += part.duration }
                return (clock, part)
            }
        }
        let a = timed(first), b = timed(second)
        var result: [Part] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if j >= b.count || (i < a.count && a[i].time <= b[j].time) {
                result.append(a[i].part); i += 1
            } else {
                result.append(b[j].part); j += 1
            }
        }
        return result
    }

    /// Only for a test run: the plan cut to its first `count` segments (with what they need),
    /// its playlists ending there.
    func truncated(toSegments count: Int) -> HLSDownloadPlan {
        var kept: [Part] = []
        var seen = 0
        var keptFiles = Set<String>()
        for part in parts {
            if part.duration > 0 {
                guard seen < count else { continue }
                seen += 1
            }
            kept.append(part)
            keptFiles.insert(part.file)
        }
        var cut = playlists
        for (name, text) in playlists where name != "index.m3u8" {
            var lines: [String] = []
            var held: [String] = []
            for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                if line.hasPrefix("#EXTINF") || line.hasPrefix("#EXT-X-DISCONTINUITY") || line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME") {
                    held.append(line)
                } else if !line.isEmpty, !line.hasPrefix("#") {
                    if keptFiles.contains(line) { lines += held + [line] }
                    held = []
                } else if line != "#EXT-X-ENDLIST" {
                    lines.append(line)
                }
            }
            while lines.last?.isEmpty == true { lines.removeLast() }
            cut[name] = (lines + ["#EXT-X-ENDLIST"]).joined(separator: "\n") + "\n"
        }
        return HLSDownloadPlan(entry: entry, playlists: cut, parts: kept)
    }

    // MARK: Text

    private static let ignoredTags = ["#EXT-X-PART:", "#EXT-X-PART-INF", "#EXT-X-PRELOAD-HINT", "#EXT-X-RENDITION-REPORT",
                                      "#EXT-X-SKIP", "#EXT-X-SERVER-CONTROL", "#EXT-X-CONTENT-STEERING", "#EXT-X-SESSION-KEY"]
    /// The extensions a saved file keeps (anything else, often a disguise such as .jpg or
    /// .html, becomes what the playlist's segments are).
    private static let mediaExtensions: Set<String> = ["ts", "m4s", "mp4", "m4a", "m4v", "aac", "mp3", "ac3", "ec3", "cmfv", "cmfa", "key"]

    private static func extensionFor(_ url: URL, fallback: String) -> String {
        let ext = url.pathExtension.lowercased()
        return mediaExtensions.contains(ext) ? ext : fallback
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// An HLS attribute list (`NAME=value,URI="…"`), kept in order so it can be written back.
nonisolated struct HLSAttributes: Sendable, Equatable {
    private var items: [(name: String, value: String, quoted: Bool)] = []

    init(_ text: String) {
        var name = "", value = ""
        var readingName = true, quoted = false, wasQuoted = false
        func commit() {
            let key = name.trimmingCharacters(in: .whitespaces).uppercased()
            if !key.isEmpty { items.append((key, value, wasQuoted)) }
            name = ""; value = ""; readingName = true; quoted = false; wasQuoted = false
        }
        for character in text {
            if readingName {
                if character == "=" { readingName = false } else if character == "," { commit() } else { name.append(character) }
            } else if character == "\"" {
                quoted.toggle()
                wasQuoted = true
            } else if character == "," && !quoted {
                commit()
            } else {
                value.append(character)
            }
        }
        commit()
    }

    /// Names whose values are written in quotes (the spec's quoted-string attributes).
    private static let quotedNames: Set<String> = ["URI", "GROUP-ID", "NAME", "LANGUAGE", "ASSOC-LANGUAGE", "CODECS", "AUDIO",
                                                   "VIDEO", "SUBTITLES", "CHARACTERISTICS", "BYTERANGE", "KEYFORMAT",
                                                   "KEYFORMATVERSIONS", "INSTREAM-ID", "CHANNELS", "STABLE-RENDITION-ID",
                                                   "STABLE-VARIANT-ID", "PATHWAY-ID", "SUPPLEMENTAL-CODECS", "REQ-VIDEO-LAYOUT"]

    subscript(name: String) -> String? {
        get { items.first { $0.name == name }?.value }
        set {
            if let index = items.firstIndex(where: { $0.name == name }) {
                if let newValue { items[index].value = newValue } else { items.remove(at: index) }
            } else if let newValue {
                items.append((name, newValue, Self.quotedNames.contains(name)))
            }
        }
    }

    mutating func remove(_ name: String) { self[name] = nil }

    var text: String {
        items.map { item in
            // CLOSED-CAPTIONS=NONE is an enumerated value; a group name is quoted
            let quote = item.quoted || (Self.quotedNames.contains(item.name) && item.value.uppercased() != "NONE")
            return "\(item.name)=" + (quote ? "\"\(item.value)\"" : item.value)
        }.joined(separator: ",")
    }

    static func == (lhs: HLSAttributes, rhs: HLSAttributes) -> Bool { lhs.text == rhs.text }
}

// MARK: - Cleaning segments

/// MPEG transport stream segments as some hosts serve them: disguised as pictures, with a fake
/// image (and a cut-off packet) before the stream's real packets. Players skip ahead to the
/// packets, but AVPlayer stumbles at each segment's start (a pop in the sound every few
/// seconds), so downloads keep just the packets.
nonisolated enum TransportStream {
    static let packetSize = 188

    /// Where the real packets start (0 when they start the data, or it isn't a transport stream).
    static func start(of data: Data) -> Int {
        let limit = min(data.count, 16_384)
        guard limit >= packetSize * 3 else { return 0 }
        return data.withUnsafeBytes { raw -> Int in
            let bytes = raw.bindMemory(to: UInt8.self)
            func runs(at offset: Int) -> Bool {
                // three packets in a row (four where there's room) start with the sync byte
                let count = min(4, (bytes.count - offset) / packetSize)
                guard count >= 3 else { return false }
                return (0..<count).allSatisfy { bytes[offset + $0 * packetSize] == 0x47 }
            }
            if runs(at: 0) { return 0 }
            for offset in 1..<(limit - packetSize * 2) where bytes[offset] == 0x47 && runs(at: offset) {
                return offset
            }
            return 0
        }
    }

    /// Just the packets.
    static func cleaned(_ data: Data) -> Data {
        let offset = start(of: data)
        return offset > 0 ? data.subdata(in: data.startIndex + offset..<data.endIndex) : data
    }

    /// Just the packets, their audio's timestamps evened out (see `evenedAudio`): what
    /// AVPlayer's given of a transport stream segment, downloaded or passed on.
    static func prepared(_ data: Data) -> Data {
        evenedAudio(cleaned(data))
    }

    // MARK: Audio timestamps

    /// One audio timestamp in the data: where its five bytes are, and its value (90 kHz).
    private struct Stamp {
        var pts: Int64, ptsAt: Int
        var dts: Int64?, dtsAt: Int?
    }

    /// The AAC audio's timestamps (PES headers) and its frames' length in 90 kHz ticks.
    private static func audioStamps(_ bytes: [UInt8]) -> (stamps: [Stamp], frame: Double)? {
        let packets = bytes.count / packetSize
        guard packets > 2, bytes[0] == 0x47 else { return nil }
        func payload(_ index: Int) -> (start: Int, end: Int, pid: Int, unitStart: Bool)? {
            let base = index * packetSize
            guard bytes[base] == 0x47 else { return nil }
            let pid = (Int(bytes[base + 1] & 0x1F) << 8) | Int(bytes[base + 2])
            let control = (bytes[base + 3] >> 4) & 0x3
            var start = base + 4
            if control == 2 || control == 0 { return nil }
            if control == 3 { start += 1 + Int(bytes[base + 4]) }
            guard start < base + packetSize else { return nil }
            return (start, base + packetSize, pid, bytes[base + 1] & 0x40 != 0)
        }
        // the program map's address (PAT), then its AAC streams (PMT stream type 0x0F)
        var programMaps = Set<Int>(), audio = Set<Int>()
        for index in 0..<packets {
            guard let part = payload(index), part.unitStart else { continue }
            let table = part.start + 1 + Int(bytes[part.start])
            guard table + 8 < part.end else { continue }
            let length = (Int(bytes[table + 1] & 0x0F) << 8) | Int(bytes[table + 2])
            let end = min(table + 3 + length - 4, part.end)
            if part.pid == 0, bytes[table] == 0x00 {
                var entry = table + 8
                while entry + 4 <= end {
                    let program = (Int(bytes[entry]) << 8) | Int(bytes[entry + 1])
                    if program != 0 { programMaps.insert((Int(bytes[entry + 2] & 0x1F) << 8) | Int(bytes[entry + 3])) }
                    entry += 4
                }
            } else if programMaps.contains(part.pid), bytes[table] == 0x02, table + 12 <= end {
                let infoLength = (Int(bytes[table + 10] & 0x0F) << 8) | Int(bytes[table + 11])
                var entry = table + 12 + infoLength
                while entry + 5 <= end {
                    let type = bytes[entry], pid = (Int(bytes[entry + 1] & 0x1F) << 8) | Int(bytes[entry + 2])
                    if type == 0x0F { audio.insert(pid) }
                    entry += 5 + ((Int(bytes[entry + 3] & 0x0F) << 8) | Int(bytes[entry + 4]))
                }
            }
        }
        guard !audio.isEmpty else { return nil }
        func stamp(at offset: Int) -> Int64 {
            (Int64(bytes[offset] >> 1) & 0x07) << 30 | Int64(bytes[offset + 1]) << 22
                | (Int64(bytes[offset + 2] >> 1) & 0x7F) << 15 | Int64(bytes[offset + 3]) << 7 | Int64(bytes[offset + 4] >> 1)
        }
        var stamps: [Stamp] = []
        var frame: Double?
        let rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        for index in 0..<packets {
            guard let part = payload(index), part.unitStart, audio.contains(part.pid) else { continue }
            let pes = part.start
            guard pes + 14 <= part.end, bytes[pes] == 0, bytes[pes + 1] == 0, bytes[pes + 2] == 1 else { continue }
            let flags = bytes[pes + 7] >> 6
            guard flags >= 2 else { continue }
            var entry = Stamp(pts: stamp(at: pes + 9), ptsAt: pes + 9)
            if flags == 3, pes + 19 <= part.end {
                entry.dts = stamp(at: pes + 14)
                entry.dtsAt = pes + 14
            }
            stamps.append(entry)
            // the frames' length, from the first ADTS header's sample rate (1024 samples a frame)
            let es = pes + 9 + Int(bytes[pes + 8])
            if frame == nil, es + 3 < part.end, bytes[es] == 0xFF, bytes[es + 1] & 0xF0 == 0xF0 {
                let rate = Int((bytes[es + 2] >> 2) & 0x0F)
                if rate < rates.count { frame = 1024 * 90_000 / Double(rates[rate]) }
            }
        }
        guard let frame, stamps.count >= 4 else { return nil }
        return (stamps, frame)
    }

    /// Where each stamp belongs: the nearest point of the grid the frames lie on (its phase
    /// found from all of them, so every segment of a stream finds the same one).
    private static func evened(_ stamps: [Stamp], frame: Double) -> [Int64]? {
        var x = 0.0, y = 0.0
        for entry in stamps {
            let angle = (Double(entry.pts).truncatingRemainder(dividingBy: frame) / frame) * 2 * .pi
            x += cos(angle)
            y += sin(angle)
        }
        guard x != 0 || y != 0 else { return nil }
        var phase = atan2(y, x) / (2 * .pi) * frame
        if phase < 0 { phase += frame }
        // the timestamps were rounded to a coarser clock (their differences' common divisor):
        // the phase is a point of that clock, the same one for every segment of the stream
        // (the average alone wanders by a few ticks from segment to segment)
        var step: Int64 = 0
        for entry in stamps.dropFirst() { step = gcd(step, abs(entry.pts - stamps[0].pts)) }
        if step > 1, Double(step) < frame / 4, frame.truncatingRemainder(dividingBy: Double(step)) == 0 {
            let lattice = Double(stamps[0].pts % step)
            phase = (lattice + ((phase - lattice) / Double(step)).rounded() * Double(step)).truncatingRemainder(dividingBy: frame)
            if phase < 0 { phase += frame }
        }
        let evened = stamps.map { entry -> Int64 in
            let steps = ((Double(entry.pts) - phase) / frame).rounded()
            return Int64((phase + steps * frame).rounded())
        }
        // only timestamps a little off their frames: anything else isn't this, and is left alone
        let wild = zip(stamps, evened).filter { abs($0.0.pts - $0.1) > Int64(frame / 4) }.count
        return wild * 10 > stamps.count ? nil : evened
    }

    private static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    /// Audio frames whose timestamps wander off their frames: from files that kept time in
    /// whole milliseconds (an AAC frame's 21⅓ ms stamped as 21 or 22), so segments join a few
    /// samples apart or overlapping. AVPlayer follows the timestamps, cutting or padding those
    /// samples: the sound pops.
    static func hasUnevenAudio(_ data: Data) -> Bool {
        let bytes = [UInt8](cleaned(data))
        guard let found = audioStamps(bytes), let evened = evened(found.stamps, frame: found.frame) else { return false }
        return zip(found.stamps, evened).contains { abs($0.0.pts - $0.1) > 1 }
    }

    /// The audio's timestamps put back on their frames' regular grid (see `hasUnevenAudio`),
    /// so it plays through without a seam. Anything else is left as it was.
    static func evenedAudio(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        guard let found = audioStamps(bytes), let evened = evened(found.stamps, frame: found.frame),
              zip(found.stamps, evened).contains(where: { $0.0.pts != $0.1 })
        else { return data }
        func write(_ value: Int64, at offset: Int) {
            let value = value & 0x1_FFFF_FFFF
            bytes[offset] = (bytes[offset] & 0xF0) | UInt8((value >> 29) & 0x0E) | 0x01
            bytes[offset + 1] = UInt8((value >> 22) & 0xFF)
            bytes[offset + 2] = UInt8((value >> 14) & 0xFE) | 0x01
            bytes[offset + 3] = UInt8((value >> 7) & 0xFF)
            bytes[offset + 4] = UInt8((value << 1) & 0xFE) | 0x01
        }
        for (entry, pts) in zip(found.stamps, evened) {
            write(pts, at: entry.ptsAt)
            if let dts = entry.dts, let at = entry.dtsAt { write(pts - (entry.pts - dts), at: at) }
        }
        return Data(bytes)
    }
}

// MARK: - Streaming disguised segments

/// Streams whose segments come disguised as pictures (see `TransportStream`) play through the
/// phone's loopback server, which hands AVPlayer just their packets: their playlists are
/// rewritten to point there. Streams named as media are left alone (they play as they are,
/// AirPlay included).
nonisolated enum DisguisedSegments {
    nonisolated enum Kind: Equatable, Sendable {
        /// A variant's or rendition's playlist.
        case playlist
        /// A media segment (`fragmented`: fMP4, after an `#EXT-X-MAP`).
        case segment(fragmented: Bool)
        /// Keys, init sections and the like: fetched as they are.
        case other
    }

    /// Named as anything but media: ".image", ".jpg", ".png", ".html"… (no name says nothing).
    static func isDisguised(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return !ext.isEmpty && !mediaExtensions.contains(ext)
    }

    private static let mediaExtensions: Set<String> = ["ts", "m4s", "mp4", "m4a", "m4v", "aac", "mp3", "ac3", "ec3", "cmfv",
                                                       "cmfa", "vtt", "webvtt", "m3u8", "key", "mpegts", "fmp4"]

    /// The media playlist to look at from a master (its first variant); nil for a media playlist.
    static func firstMediaPlaylist(_ text: String, url: URL) -> URL? {
        var afterVariant = false
        for line in lines(text) {
            if line.hasPrefix("#EXT-X-STREAM-INF") {
                afterVariant = true
            } else if afterVariant, !line.hasPrefix("#") {
                return URL(string: line, relativeTo: url)?.absoluteURL
            }
        }
        return nil
    }

    /// The audio rendition's playlist the master's first variant plays with (its default one,
    /// else its first), when the audio is a playlist of its own.
    static func audioPlaylist(_ text: String, url: URL) -> URL? {
        var renditions: [HLSAttributes] = []
        var group: String?
        for line in lines(text) {
            if line.hasPrefix("#EXT-X-MEDIA:") {
                let attributes = HLSAttributes(String(line.dropFirst("#EXT-X-MEDIA:".count)))
                if attributes["TYPE"]?.uppercased() == "AUDIO", attributes["URI"] != nil { renditions.append(attributes) }
            } else if line.hasPrefix("#EXT-X-STREAM-INF:"), group == nil {
                group = HLSAttributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))["AUDIO"]
            }
        }
        let options = renditions.filter { $0["GROUP-ID"] == group }
        let chosen = options.first { $0["DEFAULT"]?.uppercased() == "YES" } ?? options.first
        return chosen?["URI"].flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
    }

    /// A segment to look inside: the second (the first can be a short lead-in), else the first.
    static func sampleSegment(_ text: String, url: URL) -> URL? {
        let segments = lines(text).filter { !$0.hasPrefix("#") }.prefix(2)
        return segments.last.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
    }

    /// Whether a media playlist's segments are disguised (its first few).
    static func areDisguised(_ text: String, url: URL) -> Bool {
        let segments = lines(text).filter { !$0.hasPrefix("#") }.prefix(3)
            .compactMap { URL(string: $0, relativeTo: url)?.absoluteURL }
        return !segments.isEmpty && segments.allSatisfy(isDisguised)
    }

    /// The playlist with every address made absolute (it's served from elsewhere) and passed
    /// through `route`, which may point it at the loopback server.
    static func rewrite(_ text: String, url: URL, route: (URL, Kind) -> URL) -> String {
        var output: [String] = []
        var nextIsPlaylist = false
        var fragmented = false
        func address(_ uri: String, _ kind: Kind) -> String {
            guard let absolute = URL(string: uri, relativeTo: url)?.absoluteURL,
                  absolute.scheme == "http" || absolute.scheme == "https"
            else { return uri } // skd:// and the like stay as they are
            return route(absolute, kind).absoluteString
        }
        func withURI(_ line: String, tag: String, _ kind: Kind) -> String {
            var attributes = HLSAttributes(String(line.dropFirst(tag.count)))
            guard let uri = attributes["URI"] else { return line }
            attributes["URI"] = address(uri, kind)
            return tag + attributes.text
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF") {
                nextIsPlaylist = true
                output.append(line)
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                output.append(withURI(line, tag: "#EXT-X-MEDIA:", .playlist))
            } else if line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF:") {
                output.append(withURI(line, tag: "#EXT-X-I-FRAME-STREAM-INF:", .playlist))
            } else if line.hasPrefix("#EXT-X-MAP:") {
                fragmented = true
                output.append(withURI(line, tag: "#EXT-X-MAP:", .other))
            } else if let tag = ["#EXT-X-KEY:", "#EXT-X-SESSION-KEY:", "#EXT-X-PRELOAD-HINT:", "#EXT-X-RENDITION-REPORT:",
                                 "#EXT-X-PART:"].first(where: { line.hasPrefix($0) }) {
                output.append(withURI(line, tag: tag, .other))
            } else if line.hasPrefix("#") {
                output.append(line)
            } else {
                output.append(address(line, nextIsPlaylist ? .playlist : .segment(fragmented: fragmented)))
                nextIsPlaylist = false
            }
        }
        return output.joined(separator: "\n") + "\n"
    }

    /// An address as one path piece (base64url), and back.
    static func encode(_ url: URL) -> String {
        Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ piece: String) -> URL? {
        var base64 = piece.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) else { return nil }
        return URL(string: text)
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

// MARK: - Fetching politely

/// What to do about a file that didn't come: when to try again, and whether the server's
/// asking SciRoo to slow down.
nonisolated enum DownloadRetry {
    nonisolated enum Verdict: Equatable, Sendable {
        case done
        /// Try again after this long; `slowDown`: the server's rate-limiting.
        case retry(after: TimeInterval, slowDown: Bool)
        /// The link's gone stale (signed addresses expire): fetch the stream again.
        case refresh
        /// Offline: wait for the network to come back.
        case offline
        case fail(String)
    }

    /// Tries per file before giving up (waiting for the network doesn't count).
    static let attempts = 8

    /// `attempt` counts from 1. `jitter` (0…1) spreads retries out.
    static func verdict(status: Int?, error: URLError.Code?, retryAfter: String?, attempt: Int, jitter: Double = 0.5,
                        now: Date = .now) -> Verdict {
        if let error {
            switch error {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .secureConnectionFailed, .resourceUnavailable, .backgroundSessionWasDisconnected, .badServerResponse,
                 .cannotParseResponse, .zeroByteResource, .callIsActive, .cannotLoadFromNetwork:
                return attempt >= attempts ? .fail("The connection kept failing.") : .retry(after: backoff(attempt, jitter: jitter), slowDown: false)
            default:
                return .fail("The download failed (\(error.rawValue)).")
            }
        }
        guard let status else { return .fail("The server didn't answer.") }
        switch status {
        case 200..<300:
            return .done
        case 429, 503:
            guard attempt < attempts else {
                return .fail("The video server kept asking to slow down. Start it again to carry on: it picks up where it stopped.")
            }
            let asked = retryAfter.flatMap { Self.retryAfter($0, now: now) }
            return .retry(after: min(max(asked ?? backoff(attempt, jitter: jitter), 1), 300), slowDown: true)
        case 401, 403, 404, 410:
            return .refresh
        case 408, 425, 500..<600:
            return attempt >= attempts ? .fail("The video server kept failing (HTTP \(status)).")
                                       : .retry(after: backoff(attempt, jitter: jitter), slowDown: status != 408)
        default:
            return .fail("The video server answered HTTP \(status).")
        }
    }

    /// 1, 2, 4, 8… seconds (at most a minute), spread by `jitter`.
    static func backoff(_ attempt: Int, jitter: Double) -> TimeInterval {
        let base = min(pow(2, Double(max(attempt - 1, 0))), 60)
        return base * (0.75 + 0.5 * min(max(jitter, 0), 1))
    }

    /// `Retry-After`: seconds, or an HTTP date.
    static func retryAfter(_ value: String, now: Date) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(trimmed) { return max(seconds, 0) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: trimmed).map { max($0.timeIntervalSince(now), 0) }
    }
}

/// How many files to fetch at once: more while the server keeps up, half as many (and a
/// pause) when it says to slow down.
nonisolated struct DownloadPace: Sendable, Equatable {
    static let start = 4, most = 6, least = 1
    /// Successes in a row before one more at once.
    static let growAfter = 12

    private(set) var limit = DownloadPace.start
    private(set) var resumeAt: Date?
    private var streak = 0

    init() {}

    mutating func succeeded() {
        streak += 1
        if streak >= Self.growAfter, limit < Self.most {
            limit += 1
            streak = 0
        }
    }

    mutating func slowDown(for seconds: TimeInterval, now: Date = .now) {
        limit = max(Self.least, limit / 2)
        streak = 0
        let until = now.addingTimeInterval(seconds)
        if resumeAt.map({ until > $0 }) ?? true { resumeAt = until }
    }

    /// How long to hold off before starting another file (0: go).
    func wait(now: Date = .now) -> TimeInterval {
        max(resumeAt?.timeIntervalSince(now) ?? 0, 0)
    }
}

/// How fast a download's going, over the last few seconds.
nonisolated struct DownloadSpeed: Sendable, Equatable {
    private var samples: [(date: Date, bytes: Int64)] = []
    static let window: TimeInterval = 8

    init() {}

    mutating func add(_ bytes: Int64, at date: Date = .now) {
        samples.append((date, bytes))
        samples.removeAll { date.timeIntervalSince($0.date) > Self.window }
    }

    /// Bytes a second (nil until there's something to go on).
    func rate(at date: Date = .now) -> Double? {
        let recent = samples.filter { date.timeIntervalSince($0.date) <= Self.window }
        guard let first = recent.first, recent.count >= 2 || date.timeIntervalSince(first.date) >= 1 else { return nil }
        let span = max(date.timeIntervalSince(first.date), 1)
        return Double(recent.reduce(0) { $0 + $1.bytes }) / span
    }

    static func == (lhs: DownloadSpeed, rhs: DownloadSpeed) -> Bool {
        lhs.samples.map(\.bytes) == rhs.samples.map(\.bytes) && lhs.samples.map(\.date) == rhs.samples.map(\.date)
    }
}

// MARK: - Serving downloads to the player

/// The little HTTP that `LocalStreamServer` speaks to AVPlayer: requests read, files'
/// types named, byte ranges worked out.
nonisolated enum LocalHTTP {
    nonisolated struct Request: Equatable, Sendable {
        var method: String
        /// The path, percent-decoded, without its leading slash.
        var path: String
        var range: String?
    }

    /// The request in `head` (everything up to the blank line), or nil if it isn't one.
    static func request(_ head: String) -> Request? {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var path = String(first[1])
        if let query = path.firstIndex(of: "?") { path = String(path[..<query]) }
        path = (path.removingPercentEncoding ?? path)
        while path.hasPrefix("/") { path.removeFirst() }
        let range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
            .map { String($0.dropFirst("range:".count)).trimmingCharacters(in: .whitespaces) }
        return Request(method: String(first[0]).uppercased(), path: path, range: range)
    }

    /// A safe path inside the downloads folder (nil for anything that'd climb out of it).
    static func safePath(_ path: String) -> String? {
        let pieces = path.split(separator: "/")
        guard !pieces.isEmpty, !pieces.contains(where: { $0 == ".." || $0 == "." || $0.hasPrefix(".") }) else { return nil }
        return pieces.joined(separator: "/")
    }

    nonisolated enum Ranged: Equatable, Sendable {
        case whole
        case part(ClosedRange<Int64>)
        case unsatisfiable
    }

    /// `bytes=start-end`, `bytes=start-` or `bytes=-suffix` against a file of `size` bytes.
    static func range(_ header: String?, size: Int64) -> Ranged {
        guard let header, header.lowercased().hasPrefix("bytes=") else { return .whole }
        let spec = header.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
        let pieces = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard pieces.count == 2, size > 0 else { return size == 0 ? .whole : .unsatisfiable }
        if pieces[0].isEmpty {
            guard let suffix = Int64(pieces[1]), suffix > 0 else { return .unsatisfiable }
            return .part(max(size - suffix, 0)...(size - 1))
        }
        guard let start = Int64(pieces[0]), start < size else { return .unsatisfiable }
        let end = Int64(pieces[1]).map { min($0, size - 1) } ?? (size - 1)
        guard end >= start else { return .unsatisfiable }
        return .part(start...end)
    }

    static func contentType(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "m3u8": "application/vnd.apple.mpegurl"
        case "ts": "video/mp2t"
        case "m4s", "mp4", "m4v", "cmfv": "video/mp4"
        case "m4a", "cmfa": "audio/mp4"
        case "aac": "audio/aac"
        case "mp3": "audio/mpeg"
        case "ac3": "audio/ac3"
        case "ec3": "audio/eac3"
        case "vtt": "text/vtt"
        default: "application/octet-stream"
        }
    }

    static func head(status: Int, headers: [(String, String)]) -> String {
        let reason = [200: "OK", 206: "Partial Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                      404: "Not Found", 405: "Method Not Allowed", 410: "Gone", 416: "Range Not Satisfiable",
                      429: "Too Many Requests", 500: "Internal Server Error", 502: "Bad Gateway",
                      503: "Service Unavailable", 504: "Gateway Timeout"][status] ?? (status >= 400 ? "Error" : "OK")
        return (["HTTP/1.1 \(status) \(reason)"] + headers.map { "\($0.0): \($0.1)" }).joined(separator: "\r\n") + "\r\n\r\n"
    }
}
