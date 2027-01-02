import Foundation
import Observation

/// The home page's lists (from AniList, see `Discover`), and Browse's genres. The lists are
/// kept for half an hour, so switching tabs doesn't refetch, and saved, so the next launch shows
/// the last ones at once while the new ones load.
@Observable
final class BrowseStore {
    private(set) var home: HomeFeed?
    private(set) var phase: LoadPhase = .idle
    @ObservationIgnored private var loadedAt: Date?
    /// The loading that's going on, whichever page asked for it.
    @ObservationIgnored private var loading: Task<Void, Never>?

    var genres: [BrowseCategory] { BrowseCategory.genres }

    func loadHome(force: Bool = false) async {
        if !force, home != nil, let loadedAt, Date.now.timeIntervalSince(loadedAt) < 1800 { return }
        // on its own, not the page's: made again while it starts (a Mac's window does that), a page
        // took its request with it, and the next one left it to a load that was already gone
        let load = loading ?? Task {
            await fetchHome()
            loading = nil
        }
        loading = load
        await load.value
    }

    private func fetchHome() async {
        if home == nil, let saved = await Self.saved() {
            home = saved
            phase = .loaded
            LaunchClock.feedWasSaved = true
        }
        if home == nil { phase = .loading }
        do {
            let fresh = try await Discover.home()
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

    // MARK: The tiles' art

    /// A show for each of Browse's tiles, by the list's path.
    private(set) var art: [String: CategoryArt] = [:]
    @ObservationIgnored private var artLoading = false
    @ObservationIgnored private var artLoadedAt: Date?

    nonisolated private struct SavedArt: Codable {
        var date: Date
        var art: [String: CategoryArt]
    }

    nonisolated static let savedArtURL = AppFolders.caches.appending(path: "browse-art.json")

    /// The saved covers at once, and new ones when those are a day old (lists change slowly).
    /// Without them a tile is its colour and name.
    func loadArt(from file: URL = savedArtURL) async {
        guard !artLoading, artLoadedAt.map({ Date.now.timeIntervalSince($0) > 86_400 }) ?? true else { return }
        artLoading = true
        defer { artLoading = false }
        if art.isEmpty, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(SavedArt.self, from: data) {
            art = saved.art
            artLoadedAt = saved.date
            if Date.now.timeIntervalSince(saved.date) < 86_400 { return }
        }
        guard let fresh = try? await Discover.art() else { return }
        art = fresh
        artLoadedAt = .now
        if let data = try? JSONEncoder().encode(SavedArt(date: .now, art: fresh)) { try? data.write(to: file, options: .atomic) }
    }

    // MARK: Saved feed

    nonisolated private struct Saved: Codable {
        var date: Date
        var feed: HomeFeed
    }

    nonisolated static let savedFeedURL = AppFolders.caches.appending(path: "home-feed-anilist.json")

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
