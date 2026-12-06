import Foundation
import Observation

/// The home feed, shared by the Home and Browse tabs (Browse takes its genre list from it).
/// It's kept for ten minutes, so switching tabs doesn't refetch.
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
        if home == nil { phase = .loading }
        do {
            home = try await HiAnime.shared.home()
            loadedAt = .now
            phase = .loaded
        } catch is CancellationError {
            if home == nil { phase = .idle }
        } catch {
            // keep showing the feed we have; only an empty screen shows the error
            if home == nil { phase = .failed(ProviderError(error)) }
        }
    }
}
