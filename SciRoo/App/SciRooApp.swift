import SwiftUI
import AVFoundation

@main
struct SciRooApp: App {
    @State private var history = HistoryStore()
    @State private var browse = BrowseStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // posters: keep plenty cached so scrolling back through rows doesn't refetch
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20, directory: nil)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(history)
                .environment(browse)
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
            }
        }
    }
}
