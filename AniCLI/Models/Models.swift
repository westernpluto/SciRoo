import Foundation

// Value types are `nonisolated` so their Codable/Hashable conformances can be used from any
// context (the target defaults to MainActor isolation).

/// The sites the app scrapes. ani-cli has used four: allanime (v4), anidb.app (5.0), hianime (5.1)
/// and Miruro (5.2+, current). allanime changed its API keys and anidb.app now redirects to an
/// unrelated site, so the two that still work are offered.
nonisolated enum Source: String, Codable, CaseIterable, Identifiable, Sendable {
    case hianime, miruro

    var id: String { rawValue }
    var name: String {
        switch self {
        case .hianime: "HiAnime"
        case .miruro: "Miruro"
        }
    }
    var defaultHost: String {
        switch self {
        case .hianime: "hianime.at"
        case .miruro: "miruro.cx"
        }
    }
}

nonisolated struct Anime: Identifiable, Hashable, Codable, Sendable {
    /// Stable and unique across sources: the hianime slug ("some-show-12345") or
    /// "miruro:<AniList id>" (Miruro's own ids can change, so history keys on AniList like ani-cli).
    let id: String
    let title: String
    var source: Source
    /// Where the source serves the show, when that differs from `id` (Miruro's watch id).
    var path: String?
    /// MyAnimeList id, when the source lists it; AniSkip needs it.
    var malID: Int?
    /// Cover art, when the listing it came from had one.
    var poster: URL?

    init(id: String, title: String, source: Source = .hianime, path: String? = nil,
         malID: Int? = nil, poster: URL? = nil) {
        self.id = id
        self.title = title
        self.source = source
        self.path = path
        self.malID = malID
        self.poster = poster
    }

    private enum CodingKeys: String, CodingKey { case id, title, source, path, malID, poster }

    /// History saved before sources existed has neither `source` nor `path`: it's hianime.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .hianime
        path = try container.decodeIfPresent(String.self, forKey: .path)
        malID = try container.decodeIfPresent(Int.self, forKey: .malID)
        poster = try container.decodeIfPresent(URL.self, forKey: .poster)
    }
}

nonisolated struct Episode: Identifiable, Hashable, Codable, Sendable {
    let id: String      // hianime episode id; the episode number on Miruro
    let number: String  // "1", "12.5", ...

    /// Numeric value used for ordering ("12.5" sorts between 12 and 13).
    var sortKey: Double { Double(number) ?? .greatestFiniteMagnitude }
    /// Whole episode number, used by AniSkip (which has no half episodes).
    var integerNumber: Int? { Int(number) }
}

nonisolated enum AudioMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case sub, dub
    var id: String { rawValue }
    var label: String { self == .sub ? "Sub" : "Dub" }
    var toggled: AudioMode { self == .sub ? .dub : .sub }
}

nonisolated struct StreamVariant: Identifiable, Hashable, Sendable {
    let height: Int
    let width: Int
    let bandwidth: Int
    let url: URL
    var id: URL { url }
    var label: String { height > 0 ? "\(height)p" : "Default" }
}

nonisolated struct SubtitleTrack: Identifiable, Hashable, Sendable {
    let label: String
    let url: URL
    let isDefault: Bool
    var id: URL { url }
}

nonisolated struct StreamInfo: Sendable {
    let master: URL
    let variants: [StreamVariant]   // best first
    let referer: String             // may be empty
    let subtitles: [SubtitleTrack]
    /// MyAnimeList id (from the embed URL or the source's listing); used for AniSkip intro/outro times.
    let malID: Int?
    /// Some Miruro servers also check `Origin`.
    var origin: String? = nil
    /// The server it came from, when the source names several.
    var server: String? = nil
    /// Other servers that answered, best first; the player moves on to them if this one fails.
    var fallbacks: [StreamInfo] = []

    var subtitleURL: URL? { (subtitles.first(where: \.isDefault) ?? subtitles.first)?.url }

    /// Headers the stream host expects (ani-cli passes them with `--referrer` / `-H`).
    var httpHeaders: [String: String] {
        var headers: [String: String] = [:]
        if !referer.isEmpty { headers["Referer"] = referer }
        if let origin, !origin.isEmpty { headers["Origin"] = origin }
        return headers
    }
}

nonisolated struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    let anime: Anime
    var lastEpisode: String
    var mode: AudioMode
    var updated: Date
    var id: String { anime.id }
}

nonisolated struct EpisodeProgress: Codable, Hashable, Sendable {
    var position: Double
    var duration: Double

    var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
    /// Within the last 90 seconds (credits) counts as watched.
    var isFinished: Bool { duration > 0 && position >= duration - 90 }
    /// Worth offering to resume: past the cold open and not finished.
    var isResumable: Bool { position > 15 && !isFinished }
}

/// A request to open the player, passed to `fullScreenCover(item:)`.
nonisolated struct PlayerRequest: Identifiable, Hashable, Sendable {
    let anime: Anime
    let episodes: [Episode]
    let startIndex: Int
    let mode: AudioMode
    var id: String { "\(anime.id)#\(episodes[startIndex].id)#\(mode.rawValue)" }
}
