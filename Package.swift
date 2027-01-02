// swift-tools-version: 6.2
//
// SciRoo's platform-independent core (models, the scrapers, combining sources, caches and
// parsers) and its tests, built with SwiftPM so they run anywhere Swift does, Linux included,
// in seconds and without a simulator:
//
//     swift test                          # the unit tests (offline)
//     SCIROO_LIVE=1 swift test            # plus the live suites, against the real sites
//
// The app itself (SwiftUI, AVFoundation) is built from SciRoo.xcodeproj; it compiles these same
// files with the same settings: main-actor isolation by default, approachable concurrency.
import PackageDescription

let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "SciRooCore",
    platforms: [.macOS("15.0"), .iOS("18.0")],
    targets: [
        .target(
            name: "SciRoo",
            path: "SciRoo",
            exclude: [
                "Views", "Mac", "Assets.xcassets", "Info.plist",
                "App/AppDelegate.swift", "App/RootView.swift", "App/SciRooApp.swift",
                "Networking/CloudflareChallengeView.swift",
                "Stores/DownloadStore.swift", "Stores/HLSDownloader.swift", "Stores/LocalStreamServer.swift",
                "Stores/DownloadBackground.swift",
            ],
            sources: [
                "Models", "Provider",
                "Networking/SafariHTTPClient.swift", "Networking/SiteAddress.swift",
                "Stores/Preferences.swift", "Stores/BrowseStore.swift", "Stores/HistoryStore.swift",
                "Stores/DownloadModels.swift", "Stores/HLSDownload.swift", "Stores/SeriesPosterStore.swift", "App/LaunchClock.swift",
            ],
            swiftSettings: settings
        ),
        .testTarget(
            name: "SciRooTests",
            dependencies: ["SciRoo"],
            path: "SciRooTests",
            // these drive the app's UI and player (UIKit, AVFoundation) or the ASS renderer (CoreText): Xcode only
            exclude: ["Live/LayoutSnapshotTests.swift", "Live/LivePlaybackTests.swift", "Live/LiveSubtitleScreenTests.swift", "Device", "Reference"],
            swiftSettings: settings
        ),
    ]
)
