import Foundation

/// Which audio a stream holds, and which of its tracks Sub and Dub mean. Some hosts serve one
/// stream with both the Japanese and the English audio in it, and mark English as the default
/// (Sasaki and Peeps Season 2, 2026-12-10): left to itself the player takes the default (or the
/// phone's language), so Sub played the dub. Here Sub is the original audio (Japanese, or the
/// show's own language: Chinese for a donghua) and Dub is English, whatever the stream marks as
/// its default.
nonisolated enum AudioLanguage {
    nonisolated enum Spoken: Equatable, Sendable {
        case japanese, english, other, unknown
    }

    /// One audio track as a playlist (or the player) names it.
    nonisolated struct Track: Equatable, Sendable {
        var language: String?
        var name: String?
        var isDefault = false
    }

    /// What a track's language tag ("ja", "jpn", "en-US") or name ("Japanese", "English",
    /// "日本語") says it is.
    static func spoken(_ track: Track) -> Spoken {
        let tag = (track.language ?? "").lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        switch tag {
        case "ja", "jpn", "jp": return .japanese
        case "en", "eng": return .english
        case "", "und", "mul", "zxx": break // says nothing
        default: return .other
        }
        let name = (track.name ?? "").lowercased()
        if name.contains("japanese") || name.contains("日本語") || name == "jpn" || name == "jp" { return .japanese }
        if name.contains("english") || name == "eng" || name == "en" { return .english }
        if name.isEmpty || name.hasPrefix("audio") || name.hasPrefix("track") || ["default", "main", "stereo"].contains(name) {
            return .unknown
        }
        return .other
    }

    /// The track to play for `mode`: for Sub the Japanese one, else the show's own (any that
    /// isn't English); for Dub the English one. Nil when none fits or it can't be told (the
    /// player's own choice stands).
    static func pick(_ tracks: [Track], for mode: AudioMode) -> Int? {
        let spoken = tracks.map(spoken)
        switch mode {
        case .sub:
            return spoken.firstIndex(of: .japanese) ?? spoken.firstIndex(of: .other)
        case .dub:
            return spoken.firstIndex(of: .english)
        }
    }

    /// The stream's declared audio is only the other mode's: an English-only stream offered as
    /// Sub, or a Japanese-only one offered as Dub (a source's sub and dub mixed up). Undeclared
    /// audio (most streams carry theirs inside the video) says nothing.
    static func contradicts(_ tracks: [Track], mode: AudioMode) -> Bool {
        let spoken = tracks.map(spoken).filter { $0 != .unknown }
        guard !spoken.isEmpty else { return false }
        switch mode {
        case .sub: return spoken.allSatisfy { $0 == .english }
        case .dub: return !spoken.contains(.english) && spoken.contains(.japanese)
        }
    }

    /// The languages the player should prefer for `mode`, before the stream's tracks are known.
    static func preferredLanguages(for mode: AudioMode) -> [String] {
        mode == .sub ? ["ja"] : ["en"]
    }

    /// What a stream link's own path says it is ("…/dub/1080/…", "…-sub.m3u8"), if anything:
    /// a server filed under the wrong mode gives itself away.
    static func suggestedMode(of url: URL) -> AudioMode? {
        let text = (url.path() + " " + (url.query() ?? "")).lowercased()
        let words = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let dub = !words.isDisjoint(with: ["dub", "dubbed", "dubs"])
        let sub = !words.isDisjoint(with: ["sub", "subbed", "subs", "softsub", "hardsub", "ssub", "raw"])
        switch (sub, dub) {
        case (true, false): return .sub
        case (false, true): return .dub
        default: return nil
        }
    }
}
