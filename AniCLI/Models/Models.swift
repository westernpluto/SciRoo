import Foundation

// Value types are `nonisolated` so their Codable/Hashable conformances can be used from any
// context (the target defaults to MainActor isolation).

nonisolated struct Anime: Identifiable, Hashable, Codable, Sendable {
    let id: String      // hianime slug, e.g. "some-show-12345"
    let title: String
}

nonisolated struct Episode: Identifiable, Hashable, Codable, Sendable {
    let id: String      // hianime episode id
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
    let referer: String
    let subtitles: [SubtitleTrack]
    /// MyAnimeList id carried by the embed URL; used for AniSkip intro/outro times.
    let malID: Int?

    var subtitleURL: URL? { (subtitles.first(where: \.isDefault) ?? subtitles.first)?.url }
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
