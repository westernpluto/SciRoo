#if os(iOS)
import UIKit

/// Downloads run in background URLSessions; when they finish while SciRoo isn't running, iOS
/// relaunches it in the background and hands over a completion handler to call once the
/// session's events have been delivered.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var backgroundCompletions: [String: () -> Void] = [:]

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // the downloads' background task: its handler must be registered while launching
        DownloadStore.shared.background.register()
        // ready for downloads and streams that play through it
        Task { _ = await LocalStreamServer.shared.start() }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == DownloadEngine.filesSessionIdentifier else {
            // the HLS session of downloads before SciRoo's own downloader: nothing to deliver
            completionHandler()
            return
        }
        Self.backgroundCompletions[identifier] = completionHandler
        _ = DownloadStore.shared // recreates the session, which then delivers its events
    }

    static func finishBackgroundEvents(_ identifier: String?) {
        guard let identifier, let completion = backgroundCompletions.removeValue(forKey: identifier) else { return }
        completion()
    }
}
#endif
