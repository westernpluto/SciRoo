#if os(iOS)
import BackgroundTasks
import UIKit

/// Keeps downloads going while SciRoo's in the background: iOS's continued-processing task,
/// asked for when you start a download (iOS shows its progress, and you can stop it there),
/// else the half a minute or so any app gets. When iOS ends that time, `onExpire` pauses the
/// downloads; they carry on by themselves when SciRoo's open again (`onForeground`).
final class DownloadBackground {
    static let identifier = (Bundle.main.bundleIdentifier ?? "dev.sciroo.SciRoo") + ".downloads"

    var onExpire: (() -> Void)?
    var onForeground: (() -> Void)?
    var onBackground: (() -> Void)?

    private var task: BGContinuedProcessingTask?
    private var requested = false
    private var registered = false
    private var grace: UIBackgroundTaskIdentifier = .invalid
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DownloadStore.shared.background.enteredBackground() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DownloadStore.shared.background.enteringForeground() }
        })
    }

    /// Registers the task's handler: at launch, as iOS requires.
    func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            MainActor.assumeIsolated { DownloadStore.shared.background.started(task) }
        }
    }

    /// Asks iOS to let the downloads finish in the background (once, while they run).
    func begin(title: String, subtitle: String) {
        // iOS grants it only to an app on screen, for what you've just asked it to do
        guard task == nil, !requested, registered, UIApplication.shared.applicationState != .background else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            requested = true
        } catch {
            // not offered here: the downloads still run while SciRoo's open (and briefly after)
            requested = false
        }
    }

    /// How far the downloads have got, for iOS's progress display.
    func update(fraction: Double, subtitle: String) {
        guard let task else { return }
        task.progress.completedUnitCount = Int64((min(max(fraction, 0), 1) * 1000).rounded())
        task.updateTitle(task.title, subtitle: subtitle)
    }

    /// All done (or nothing left to do).
    func end() {
        task?.setTaskCompleted(success: true)
        task = nil
        requested = false
        endGrace()
    }

    private func started(_ task: BGTask) {
        guard let task = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        self.task = task
        task.progress.totalUnitCount = 1000
        task.expirationHandler = Self.expiry()
    }

    /// Made outside the main actor: iOS may call it from any thread.
    private nonisolated static func expiry() -> @Sendable () -> Void {
        {
            Task { @MainActor in DownloadStore.shared.background.expired() }
        }
    }

    private func expired() {
        task?.setTaskCompleted(success: false)
        task = nil
        requested = false
        // stopped from iOS's display while SciRoo's on screen: the downloads simply carry on here
        guard UIApplication.shared.applicationState == .background else { return }
        onExpire?()
        endGrace()
    }

    private func enteredBackground() {
        onBackground?()
    }

    /// The short time any app gets in the background, when there's no continued-processing task.
    func holdOn() {
        guard task == nil, grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "Downloads") {
            MainActor.assumeIsolated {
                let store = DownloadStore.shared.background
                store.onExpire?()
                store.endGrace()
            }
        }
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }

    private func enteringForeground() {
        endGrace()
        onForeground?()
    }
}
#endif
