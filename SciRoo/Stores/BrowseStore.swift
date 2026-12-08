import Foundation
import Observation

/// The home feed, shared by the Home and Browse tabs (Browse takes its genre list from it).
/// It's kept for ten minutes, so switching tabs doesn't refetch, and saved, so the next launch
/// shows the last feed at once while the new one loads.
@Observable
final class BrowseStore {
    private(set) var home: HomeFeed?
    private(set) var phase: LoadPhase = .idle
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var loading = false

    var genres: [BrowseCategory] {
        if let genres = home?.genres, !genres.isEmpty { return genres }
        return BrowseCategory.fallbackGenres
    }

    func loadHome(force: Bool = false) async {
        if !force, home != nil, let loadedAt, Date.now.timeIntervalSince(loadedAt) < 600 { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if home == nil, let saved = await Self.saved() {
            home = saved
            phase = .loaded
            LaunchClock.feedWasSaved = true
        }
        if home == nil { phase = .loading }
        do {
            let fresh = try await HiAnime.shared.home()
            home = fresh
            loadedAt = .now
            phase = .loaded
            Self.save(fresh)
        } catch is CancellationError {
            if home == nil { phase = .idle }
        } catch {
            // keep showing the feed we have; only an empty screen shows the error
            if home == nil { phase = .failed(ProviderError(error)) }
        }
    }

    // MARK: Saved feed

    nonisolated private struct Saved: Codable {
        var date: Date
        var feed: HomeFeed
    }

    nonisolated static let savedFeedURL = URL.cachesDirectory.appending(path: "home-feed.json")

    /// The feed from an earlier launch, if it's less than three days old.
    @concurrent
    static func saved(from file: URL = savedFeedURL) async -> HomeFeed? {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              Date.now.timeIntervalSince(saved.date) < 3 * 86_400,
              !saved.feed.isEmpty
        else { return nil }
        return saved.feed
    }

    nonisolated static func save(_ feed: HomeFeed, to file: URL = savedFeedURL) {
        guard !feed.isEmpty else { return }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(Saved(date: .now, feed: feed)) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }
}
