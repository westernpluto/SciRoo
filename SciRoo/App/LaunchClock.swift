import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Launched by the UI tests (`-uiTesting YES`): start from a clean history.
nonisolated enum UITesting {
    static var isActive: Bool { UserDefaults.standard.bool(forKey: "uiTesting") }

    /// `-uiTestSearch "One Piece"`: open on Search with that query (for tests that need a show
    /// quickly without typing).
    static var searchQuery: String? {
        guard isActive, let query = UserDefaults.standard.string(forKey: "uiTestSearch"), !query.isEmpty else { return nil }
        return query
    }

    /// `-uiTestHoldControls YES`: the player's controls stay up (to look at them).
    static var holdsControls: Bool { isActive && UserDefaults.standard.bool(forKey: "uiTestHoldControls") }

    /// `-uiTestAnimations YES`: everything moves as it does for people (to film it).
    static var animates: Bool { isActive && UserDefaults.standard.bool(forKey: "uiTestAnimations") }

    static let historyFile: URL = {
        let url = URL.temporaryDirectory.appending(path: "uitest-history-\(ProcessInfo.processInfo.processIdentifier).json")
        try? FileManager.default.removeItem(at: url)
        return url
    }()
}

/// How long the app took from process start to showing the home feed: read by the UI tests
/// (through Home's accessibility value, only while UI testing) to time launches.
@MainActor
enum LaunchClock {
    private(set) static var homeReady: TimeInterval?
    /// From the app's own code starting (after the system and any test harness) to the feed.
    private(set) static var homeReadyFromApp: TimeInterval?
    /// From the app's code starting to the first screen appearing (before any feed).
    private(set) static var firstScreenFromApp: TimeInterval?
    /// Whether the first feed shown came from an earlier launch (saved) or the site.
    static var feedWasSaved = false
    private static var appStart: Date?

    static func markAppStart() {
        if appStart == nil { appStart = .now }
    }

    static func markFirstScreen() {
        guard firstScreenFromApp == nil, let appStart else { return }
        firstScreenFromApp = Date.now.timeIntervalSince(appStart)
    }

    static func markHomeReady() {
        guard homeReady == nil, let start = processStart else { return }
        homeReady = Date.now.timeIntervalSince(start)
        homeReadyFromApp = appStart.map { Date.now.timeIntervalSince($0) }
    }

    /// Marks the feed shown the first time it is; when `reporting` (UI tests), returns
    /// "ready 1.23 app 0.20 screen 0.10 saved" (or "loading"), else nothing.
    static func status(feedShown: Bool, reporting: Bool) -> String {
        if feedShown { markHomeReady() }
        guard reporting else { return "" }
        guard let homeReady else { return "loading" }
        return String(format: "ready %.2f app %.2f screen %.2f %@", homeReady, homeReadyFromApp ?? -1,
                      firstScreenFromApp ?? -1, feedWasSaved ? "saved" : "fetched")
    }

    /// When the kernel started this process.
    private static let processStart: Date? = {
        #if canImport(Darwin)
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
        let started = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000)
        #else
        return appStart
        #endif
    }()
}
