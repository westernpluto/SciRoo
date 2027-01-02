import SwiftUI
import AVFoundation

@main
struct SciRooApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #else
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var history: HistoryStore
    @State private var browse = BrowseStore()
    @State private var downloads = DownloadStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LaunchClock.markAppStart()
        // UI tests launch with `-uiTesting YES`: a fresh history each run, and no animations
        if UITesting.isActive {
            _history = State(initialValue: HistoryStore(fileURL: UITesting.historyFile))
            #if os(iOS)
            if !UITesting.animates { UIView.setAnimationsEnabled(false) }
            #endif
        } else {
            _history = State(initialValue: HistoryStore())
        }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
        // posters: keep plenty cached so scrolling back through rows doesn't refetch
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20, directory: nil)
    }

    private var root: some View {
        #if os(macOS)
        MacRootView()
        #else
        RootView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
                .environment(history)
                .environment(browse)
                .environment(downloads)
        }
        #if os(macOS)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 840)
        .commands { SciRooCommands() }
        #endif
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
        #if os(macOS)
        .defaultSize(width: 1020, height: 780)
        .commandsRemoved() // (it's opened from a show, never empty from the File menu)
        #endif

        #if os(macOS)
        Settings {
            MacSettingsView()
                .environment(history)
                .environment(browse)
                .environment(downloads)
        }
        #endif
    }
}
