import SwiftUI

/// Plays a show straight from its card: found on the sources (a list's shows are AniList's), its
/// episodes fetched, and on from where you were. One at a time; the card that asked shows it's busy.
@Observable
final class QuickPlay {
    /// The show that's being made ready.
    private(set) var opening: String?
    var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func play(_ anime: Anime, history: HistoryStore, in presenter: PlayerPresenter) {
        guard opening != anime.id else { return cancel() } // (a second click changes your mind)
        task?.cancel()
        opening = anime.id
        task = Task {
            let answer = await Self.request(for: anime, history: history)
            guard !Task.isCancelled else { return }
            opening = nil
            switch answer {
            case .success(let request): presenter.request = request
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    func cancel() {
        task?.cancel()
        opening = nil
    }

    private static func request(for anime: Anime, history: HistoryStore) async -> Result<PlayerRequest, ProviderError> {
        var show = anime
        if let entry = ShowInfo.Entry(listed: anime) {
            guard let found = await SeasonFinder.find(entry, in: history) else { return .failure(.unavailable("No source lists \(anime.title) yet.")) }
            show = found
            if show.poster == nil { show.poster = entry.cover }
        }
        let entry = history.entry(for: show)
        if let saved = entry?.anime { show.merge(saved) }
        do {
            let found = try await Catalog.episodes(for: show, preferring: entry?.chosenSource)
            guard !found.episodes.isEmpty else { return .failure(.unavailable("No source lists any episodes of \(anime.title) yet.")) }
            let mode = entry?.mode ?? AudioMode(rawValue: UserDefaults.standard.string(forKey: Prefs.defaultMode) ?? "") ?? .sub
            return .success(PlayerRequest(anime: found.anime, episodes: found.episodes,
                                          startIndex: next(in: found.episodes, of: found.anime, after: entry, history: history), mode: mode))
        } catch {
            return .failure(ProviderError(error))
        }
    }

    /// The one left off, the one after it once that's been seen, or the first.
    private static func next(in episodes: [Episode], of anime: Anime, after entry: HistoryEntry?, history: HistoryStore) -> Int {
        guard let entry, let index = episodes.firstIndex(where: { $0.number == entry.lastEpisode }) else { return 0 }
        let isSeen = history.progress(for: anime, episode: episodes[index])?.isFinished == true
        return isSeen && index + 1 < episodes.count ? index + 1 : index
    }
}
