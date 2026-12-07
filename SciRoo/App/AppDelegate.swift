import UIKit

/// Downloads run in background URLSessions; when they finish while SciRoo isn't running, iOS
/// relaunches it in the background and hands over a completion handler to call once the
/// session's events have been delivered.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var backgroundCompletions: [String: () -> Void] = [:]

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Self.backgroundCompletions[identifier] = completionHandler
        _ = DownloadStore.shared // recreates the sessions, which then deliver their events
    }

    static func finishBackgroundEvents(_ identifier: String?) {
        guard let identifier, let completion = backgroundCompletions.removeValue(forKey: identifier) else { return }
        completion()
    }
}
