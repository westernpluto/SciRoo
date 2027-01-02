#if os(macOS)
import Foundation

/// A Mac app goes on with its window behind others, or closed: all a download needs is that the Mac
/// doesn't slow SciRoo down or go to sleep by itself meanwhile (closing the lid still sleeps it; the
/// downloads carry on after).
final class DownloadBackground {
    var onExpire: (() -> Void)?
    var onForeground: (() -> Void)?
    var onBackground: (() -> Void)?
    private var activity: (any NSObjectProtocol)?

    func begin(title: String, subtitle: String) {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: title)
    }

    func update(fraction: Double, subtitle: String) {}
    func holdOn() {}

    /// All done (or nothing left to do).
    func end() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
#endif
