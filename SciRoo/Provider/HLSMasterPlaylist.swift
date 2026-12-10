import Foundation

/// Minimal HLS master playlist reader: the quality variants, and the audio tracks it declares.
/// Playback itself always uses the master URL, so AVPlayer keeps adaptive bitrate and any
/// separate audio renditions (the bug ani-cli 5.1 fixed for mpv with `audio-file`).
nonisolated struct HLSMasterPlaylist: Sendable {
    let variants: [StreamVariant]   // best first, one per resolution
    /// Separate audio renditions (`#EXT-X-MEDIA:TYPE=AUDIO`): a stream with both the Japanese and
    /// the English audio lists both. Empty when the audio is inside the video, as it usually is.
    var audio: [AudioLanguage.Track] = []

    static func parse(_ text: String, baseURL: URL) -> HLSMasterPlaylist {
        var found: [StreamVariant] = []
        var audio: [AudioLanguage.Track] = []
        var pending: [String: String]?

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#EXT-X-MEDIA:") {
                let media = attributes(String(line.dropFirst("#EXT-X-MEDIA:".count)))
                if media["TYPE"]?.uppercased() == "AUDIO" {
                    audio.append(AudioLanguage.Track(language: media["LANGUAGE"], name: media["NAME"],
                                                     isDefault: media["DEFAULT"]?.uppercased() == "YES"))
                }
            } else if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if line.hasPrefix("#") {
                continue   // I-frame playlists, media groups, comments
            } else if let attributes = pending {
                pending = nil
                guard let url = URL(string: line, relativeTo: baseURL)?.absoluteURL else { continue }
                let (width, height) = resolution(attributes["RESOLUTION"])
                // Peak BANDWIDTH: it is what AVPlayer compares `preferredPeakBitRate` against.
                let bandwidth = Int(attributes["BANDWIDTH"] ?? attributes["AVERAGE-BANDWIDTH"] ?? "") ?? 0
                found.append(StreamVariant(height: height, width: width, bandwidth: bandwidth, url: url))
            }
        }

        // Highest bandwidth per resolution, best first.
        var best: [Int: StreamVariant] = [:]
        for variant in found where (best[variant.height]?.bandwidth ?? -1) < variant.bandwidth {
            best[variant.height] = variant
        }
        let sorted = best.values.sorted {
            ($0.height, $0.bandwidth) > ($1.height, $1.bandwidth)
        }
        return HLSMasterPlaylist(variants: sorted, audio: audio)
    }

    /// Parses an attribute list such as `BANDWIDTH=1,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720`.
    static func attributes(_ list: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingKey = true
        var quoted = false

        func commit() {
            let trimmedKey = key.trimmingCharacters(in: .whitespaces)
            if !trimmedKey.isEmpty { result[trimmedKey.uppercased()] = value }
            key = ""; value = ""; readingKey = true; quoted = false
        }

        for character in list {
            if readingKey {
                if character == "=" { readingKey = false } else if character == "," { commit() } else { key.append(character) }
            } else if character == "\"" {
                quoted.toggle()
            } else if character == "," && !quoted {
                commit()
            } else {
                value.append(character)
            }
        }
        commit()
        return result
    }

    private static func resolution(_ value: String?) -> (Int, Int) {
        guard let parts = value?.lowercased().split(separator: "x"), parts.count == 2,
              let width = Int(parts[0]), let height = Int(parts[1])
        else { return (0, 0) }
        return (width, height)
    }
}
