import Foundation

/// One entry point for every source, so views don't care which site a show comes from.
nonisolated enum Catalog {
    @concurrent
    static func search(_ query: String, in source: Source) async throws -> [Anime] {
        switch source {
        case .hianime: try await HiAnime.shared.search(query)
        case .miruro: try await Miruro.shared.search(query)
        }
    }

    @concurrent
    static func episodes(for anime: Anime) async throws -> [Episode] {
        switch anime.source {
        case .hianime: try await HiAnime.shared.episodes(for: anime)
        case .miruro: try await Miruro.shared.episodes(for: anime)
        }
    }

    @concurrent
    static func stream(for episode: Episode, of anime: Anime, mode: AudioMode) async throws -> StreamInfo {
        switch anime.source {
        case .hianime: try await HiAnime.shared.stream(for: episode, mode: mode)
        case .miruro: try await Miruro.shared.stream(for: episode, of: anime, mode: mode)
        }
    }
}
