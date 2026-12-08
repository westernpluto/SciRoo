import SwiftUI
import AVFoundation

@main
struct SciRooApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var history: HistoryStore
    @State private var browse = BrowseStore()
    @State private var downloads = DownloadStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // UI tests launch with `-uiTesting YES`: a fresh history each run, and no animations
        if UITesting.isActive {
            _history = State(initialValue: HistoryStore(fileURL: UITesting.historyFile))
            UIView.setAnimationsEnabled(false)
        } else {
            _history = State(initialValue: HistoryStore())
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // posters: keep plenty cached so scrolling back through rows doesn't refetch
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20, directory: nil)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(history)
                .environment(browse)
                .environment(downloads)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { history.saveNow() }
        }

        // iPhone Duo can show two windows side by side on the inner display
        // ("Open in New Window" only appears when the system allows another window).
        WindowGroup("Anime", id: "anime", for: Anime.self) { $anime in
            if let anime {
                NavigationStack {
                    AnimeDetailView(anime: anime)
                        .browseDestinations()
                }
                .measuresWideLayout()
                .environment(history)
                .environment(browse)
                .environment(downloads)
            }
        }
    }
}

/// Launched by the UI tests (`-uiTesting YES`): start from a clean history.
nonisolated enum UITesting {
    static var isActive: Bool { UserDefaults.standard.bool(forKey: "uiTesting") }

    /// `-uiTestSearch "One Piece"`: open on Search with that query (for tests that need a show
    /// quickly without typing).
    static var searchQuery: String? {
        guard isActive, let query = UserDefaults.standard.string(forKey: "uiTestSearch"), !query.isEmpty else { return nil }
        return query
    }

    static let historyFile: URL = {
        let url = URL.temporaryDirectory.appending(path: "uitest-history-\(ProcessInfo.processInfo.processIdentifier).json")
        try? FileManager.default.removeItem(at: url)
        return url
    }()
}
