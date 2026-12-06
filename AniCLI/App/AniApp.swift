import SwiftUI
import AVFoundation

@main
struct AniApp: App {
    @State private var history = HistoryStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(history)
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
                }
                .environment(history)
            }
        }
    }
}
