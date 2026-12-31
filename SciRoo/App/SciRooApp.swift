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
        LaunchClock.markAppStart()
        // UI tests launch with `-uiTesting YES`: a fresh history each run, and no animations
        if UITesting.isActive {
            _history = State(initialValue: HistoryStore(fileURL: UITesting.historyFile))
            if !UITesting.animates { UIView.setAnimationsEnabled(false) }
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
            // iOS closes a suspended app's sockets: the phone's own server is up before it's needed
            if phase == .active { Task { await LocalStreamServer.shared.checkUp() } }
        }

        // iPhone Duo can show two windows side by side on the inner display
        // ("Open in New Window" only appears when the system allows another window).
        WindowGroup("Anime", id: "anime", for: Anime.self) { $anime in
            if let anime {
                NavigationStack {
                    Group {
                        if let entry = ShowInfo.Entry(listed: anime) {
                            ListingDestination(entry: entry) // from an AniList list
                        } else {
                            AnimeDetailView(anime: anime)
                        }
                    }
                    .browseDestinations()
                }
                .measuresWideLayout()
                .hostsPlayer()
                .environment(history)
                .environment(browse)
                .environment(downloads)
            }
        }
    }
}
