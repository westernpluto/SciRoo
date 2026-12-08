import AVFoundation
import Foundation
import Observation

/// One downloaded (or downloading) episode.
nonisolated struct DownloadItem: Codable, Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable { case hls, file }
    nonisolated enum State: String, Codable, Sendable { case queued, downloading, finished, failed }

    let id: String
    var anime: Anime
    var episode: Episode
    var mode: AudioMode
    var source: Source
    var kind: Kind = .file
    var state: State = .queued
    var progress: Double = 0
    var message: String?
    /// HLS: the .movpkg's path relative to the home directory (the container moves between
    /// installs, so absolute paths go stale); files: the name in the downloads folder.
    var location: String?
    var subtitleFile: String?
    var skips: [AniSkip.Interval] = []
    var bytes: Int64 = 0
    var added: Date = .now

    static func id(_ anime: Anime, _ number: String, _ mode: AudioMode) -> String {
        "\(anime.id)#\(number)#\(mode.rawValue)"
    }

    var fileURL: URL? {
        guard let location else { return nil }
        switch kind {
        case .hls: return URL(fileURLWithPath: NSHomeDirectory()).appending(path: location)
        case .file: return DownloadPaths.folder.appending(path: location)
        }
    }

    var subtitleURL: URL? { subtitleFile.map { DownloadPaths.folder.appending(path: $0) } }
}

nonisolated struct DownloadedShow: Identifiable, Sendable {
    let anime: Anime
    let items: [DownloadItem]
    var id: String { anime.id }
}

nonisolated enum DownloadPaths {
    /// Application Support/Downloads (backed up? no: excluded below; it's re-downloadable).
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Downloads") }
    static var catalog: URL { URL.applicationSupportDirectory.appending(path: "downloads.json") }

    /// A file name for an item id ("frieren-481#3#sub" → "frieren-481_3_sub.mp4").
    static func fileName(for id: String, extension ext: String) -> String {
        let safe = String(id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
        return "\(safe).\(ext)"
    }

    /// Bytes in a file or a folder (an HLS download is a .movpkg folder).
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        if (try? url.resourceValues(forKeys: keys))?.isDirectory != true {
            return Int64((try? url.resourceValues(forKeys: keys))?.fileSize ?? 0)
        }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
}

/// How a download is made, decided from the stream (pure, covered by unit tests).
nonisolated enum DownloadPlan {
    /// The quality to download: the best at or under `preferred` (0: the best), else the lowest.
    static func variant(_ variants: [StreamVariant], preferred: Int) -> StreamVariant? {
        let sorted = variants.sorted { $0.height > $1.height }
        guard preferred > 0 else { return sorted.first }
        return sorted.first { $0.height > 0 && $0.height <= preferred } ?? sorted.last
    }

    static func isHLS(_ info: StreamInfo) -> Bool {
        info.master.pathExtension.lowercased() == "m3u8" || info.master.absoluteString.contains(".m3u8")
            || info.variants.contains { $0.url.pathExtension.lowercased() == "m3u8" }
    }
}

/// Downloads for watching offline. HLS streams (hianime, Miruro) go through AVFoundation's HLS
/// downloader, MP4s (AnimeHeaven, AnimeGG) through a background URLSession, so both carry on when
/// the app is in the background. Each download also saves the subtitles and the skip times, so
/// an episode plays fully offline. A downloaded episode always plays from the file.
@Observable
final class DownloadStore {
    static let shared = DownloadStore()

    private(set) var items: [String: DownloadItem] = [:]
    @ObservationIgnored private let engine = DownloadEngine()
    @ObservationIgnored private var poller: Task<Void, Never>?
    /// A file download's other mirrors, still to try (in memory only: after a relaunch an
    /// interrupted download is started again from the top).
    @ObservationIgnored private var mirrors: [String: [(url: URL, headers: [String: String])]] = [:]
    /// When each file download last moved: one that sits still is moved to the next mirror.
    @ObservationIgnored private var lastMoved: [String: (progress: Double, date: Date)] = [:]
    /// How long a file download may sit still before the next mirror is tried.
    static let stallLimit: TimeInterval = 30
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init() {
        if let data = try? Data(contentsOf: DownloadPaths.catalog),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        engine.onEvent = { id, event in
            Task { @MainActor in DownloadStore.shared.handle(id, event) }
        }
        engine.restore { live in
            Task { @MainActor in DownloadStore.shared.reconcile(live) }
        }
    }

    // MARK: Reading

    func item(_ anime: Anime, _ episode: Episode, _ mode: AudioMode) -> DownloadItem? {
        items[DownloadItem.id(anime, episode.number, mode)]
    }

    func items(for anime: Anime) -> [DownloadItem] {
        items.values.filter { $0.anime.id == anime.id }.sorted { $0.episode.sortKey < $1.episode.sortKey }
    }

    /// Shows with downloads, most recently added first, each with its episodes in order.
    var shows: [DownloadedShow] {
        Dictionary(grouping: items.values, by: \.anime.id).values
            .map { group in DownloadedShow(anime: group[0].anime, items: group.sorted { $0.episode.sortKey < $1.episode.sortKey }) }
            .sorted { ($0.items.map(\.added).max() ?? .distantPast) > ($1.items.map(\.added).max() ?? .distantPast) }
    }

    var totalBytes: Int64 { items.values.reduce(0) { $0 + $1.bytes } }

    /// The episode as a local stream, if it's downloaded (and still on disk).
    func localStream(for anime: Anime, episode: Episode, mode: AudioMode) -> (info: StreamInfo, skips: [AniSkip.Interval])? {
        guard let item = item(anime, episode, mode), item.state == .finished, let url = item.fileURL else { return nil }
        guard FileManager.default.fileExists(atPath: url.path()) else {
            items[item.id]?.state = .failed
            items[item.id]?.message = "The file is gone (removed to free space?)."
            scheduleSave()
            return nil
        }
        let subtitles = item.subtitleURL.flatMap { FileManager.default.fileExists(atPath: $0.path()) ? $0 : nil }
            .map { [SubtitleTrack(label: "English", url: $0, isDefault: true)] } ?? []
        let info = StreamInfo(master: url, variants: [], referer: "", subtitles: subtitles,
                              malID: anime.malID, source: item.source, server: "Downloaded")
        return (info, item.skips)
    }

    // MARK: Changing

    func download(_ episode: Episode, of anime: Anime, mode: AudioMode) {
        let id = DownloadItem.id(anime, episode.number, mode)
        if let existing = items[id], existing.state != .failed { return }
        items[id] = DownloadItem(id: id, anime: anime, episode: episode, mode: mode, source: episode.source)
        scheduleSave()
        Task { await start(id: id, episode: episode, anime: anime, mode: mode) }
    }

    func remove(_ id: String) {
        guard let item = items.removeValue(forKey: id) else { return }
        engine.cancel(id)
        for url in [item.fileURL, item.subtitleURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
        scheduleSave()
    }

    func removeAll() {
        for id in Array(items.keys) { remove(id) }
    }

    private func start(id: String, episode: Episode, anime: Anime, mode: AudioMode) async {
        do {
            let info = try await Catalog.stream(for: episode, of: anime, mode: mode, fresh: true)
            guard items[id] != nil else { return } // removed meanwhile
            let hls = DownloadPlan.isHLS(info)
            let preferred = UserDefaults.standard.integer(forKey: Prefs.preferredQuality)
            let variant = DownloadPlan.variant(info.variants, preferred: preferred)
            items[id]?.kind = hls ? .hls : .file
            items[id]?.source = info.source
            items[id]?.state = .downloading
            items[id]?.message = nil
            if hls {
                engine.startHLS(id: id, url: info.master, headers: info.httpHeaders,
                                title: "\(anime.title) – Episode \(episode.number)",
                                peakBitRate: preferred > 0 ? variant?.bandwidth : nil)
            } else {
                engine.startFile(id: id, url: variant?.url ?? info.master, headers: info.httpHeaders)
                mirrors[id] = info.fallbacks.map { (url: $0.variants.first?.url ?? $0.master, headers: $0.httpHeaders) }
                lastMoved[id] = (0, .now)
            }
            scheduleSave()
            startPolling()

            // subtitles and skip times now, so the episode plays fully offline
            async let subtitle = Self.saveSubtitle(info, id: id)
            async let skips = Self.skipTimes(info: info, anime: anime, episode: episode)
            let (subtitleFile, intervals) = await (subtitle, skips)
            items[id]?.subtitleFile = subtitleFile
            items[id]?.skips = intervals
            scheduleSave()
        } catch {
            guard items[id] != nil else { return }
            items[id]?.state = .failed
            items[id]?.message = ProviderError(error).localizedDescription
            scheduleSave()
        }
    }

    @concurrent
    private static func saveSubtitle(_ info: StreamInfo, id: String) async -> String? {
        guard let url = info.subtitleURL,
              let (body, status, _) = try? await SafariHTTPClient.shared.fetch(url, referer: info.referer, accept: "text/vtt,*/*;q=0.8"),
              (200..<300).contains(status), body.contains("-->")
        else { return nil }
        let name = DownloadPaths.fileName(for: id, extension: "vtt")
        do {
            try FileManager.default.createDirectory(at: DownloadPaths.folder, withIntermediateDirectories: true)
            try body.write(to: DownloadPaths.folder.appending(path: name), atomically: true, encoding: .utf8)
            return name
        } catch {
            return nil
        }
    }

    @concurrent
    private static func skipTimes(info: StreamInfo, anime: Anime, episode: Episode) async -> [AniSkip.Interval] {
        guard let number = episode.integerNumber else { return [] }
        var malID = info.malID ?? anime.malID
        if malID == nil { malID = await MALLookup.malID(for: anime) }
        guard let malID else { return [] }
        return await AniSkip.intervals(malID: malID, episode: number)
    }

    // MARK: Engine events

    private func handle(_ id: String, _ event: DownloadEngine.Event) {
        guard items[id] != nil else { return }
        switch event {
        case .finished(let location, let bytes):
            mirrors[id] = nil
            lastMoved[id] = nil
            items[id]?.location = location
            items[id]?.bytes = bytes
            items[id]?.progress = 1
            items[id]?.state = .finished
            items[id]?.message = nil
        case .failed(let message):
            if tryNextMirror(id) { break }
            items[id]?.state = .failed
            items[id]?.message = message
        }
        scheduleSave()
    }

    /// Moves a file download that failed or stalled to its next mirror. False when there's none.
    private func tryNextMirror(_ id: String) -> Bool {
        guard items[id]?.kind == .file, var remaining = mirrors[id], !remaining.isEmpty else { return false }
        let next = remaining.removeFirst()
        mirrors[id] = remaining
        engine.cancel(id)
        engine.startFile(id: id, url: next.url, headers: next.headers)
        items[id]?.progress = 0
        items[id]?.state = .downloading
        items[id]?.message = nil
        lastMoved[id] = (0, .now)
        startPolling()
        return true
    }

    /// After launch: downloads that were running but have no task any more were interrupted.
    private func reconcile(_ live: Set<String>) {
        for (id, item) in items where (item.state == .downloading || item.state == .queued) && !live.contains(id) {
            items[id]?.state = .failed
            items[id]?.message = "Interrupted. Download it again to retry."
        }
        if !live.isEmpty { startPolling() }
        scheduleSave()
    }

    private func startPolling() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while let self, !Task.isCancelled {
                let active = self.items.values.filter { $0.state == .downloading }
                if active.isEmpty { break }
                for item in active {
                    if let fraction = self.engine.progress(item.id), fraction != item.progress {
                        self.items[item.id]?.progress = fraction
                        self.lastMoved[item.id] = (fraction, .now)
                    } else if let moved = self.lastMoved[item.id], Date.now.timeIntervalSince(moved.date) > Self.stallLimit,
                              self.tryNextMirror(item.id) {
                        self.scheduleSave()
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
            self?.poller = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            let snapshot = Array(self.items.values)
            do {
                try FileManager.default.createDirectory(at: DownloadPaths.folder, withIntermediateDirectories: true)
                var folder = DownloadPaths.folder
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? folder.setResourceValues(values)
                try JSONEncoder().encode(snapshot).write(to: DownloadPaths.catalog, options: .atomic)
            } catch {
                // the list is rebuilt from what's on disk next time at worst
            }
        }
    }
}

/// The two background sessions and their delegate. Delegate callbacks arrive on a private queue;
/// results are handed to the store on the main actor. A finished MP4 is moved out of the
/// temporary location inside the callback, as URLSession requires.
nonisolated final class DownloadEngine: NSObject, AVAssetDownloadDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case finished(location: String, bytes: Int64)
        case failed(String)
    }

    var onEvent: (@Sendable (String, Event) -> Void)?

    private let lock = NSLock()
    private var tasks: [String: URLSessionTask] = [:]
    private var hlsLocations: [String: URL] = [:]
    private var fileResults: [String: Result<String, DownloadError>] = [:]
    private var hlsSession: AVAssetDownloadURLSession!
    private var fileSession: URLSession!

    struct DownloadError: Error { let message: String }

    override init() {
        super.init()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let bundle = Bundle.main.bundleIdentifier ?? "dev.sciroo.SciRoo"
        hlsSession = AVAssetDownloadURLSession(configuration: .background(withIdentifier: "\(bundle).downloads.hls"),
                                               assetDownloadDelegate: self, delegateQueue: queue)
        let files = URLSessionConfiguration.background(withIdentifier: "\(bundle).downloads.files")
        files.sessionSendsLaunchEvents = true
        fileSession = URLSession(configuration: files, delegate: self, delegateQueue: queue)
    }

    func startHLS(id: String, url: URL, headers: [String: String], title: String, peakBitRate: Int?) {
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers,
                                                   AVURLAssetHTTPUserAgentKey: SafariHTTPClient.userAgent])
        let configuration = AVAssetDownloadConfiguration(asset: asset, title: title)
        if let peakBitRate, peakBitRate > 0 {
            configuration.primaryContentConfiguration.variantQualifiers = [
                AVAssetVariantQualifier(predicate: NSPredicate(format: "peakBitRate <= %@", NSNumber(value: peakBitRate))),
            ]
        }
        let task = hlsSession.makeAssetDownloadTask(downloadConfiguration: configuration)
        register(task, id: id)
    }

    func startFile(id: String, url: URL, headers: [String: String]) {
        var request = URLRequest(url: url)
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        register(fileSession.downloadTask(with: request), id: id)
    }

    private func register(_ task: URLSessionTask, id: String) {
        task.taskDescription = id
        lock.withLock { tasks[id] = task }
        task.resume()
    }

    func cancel(_ id: String) {
        let task = lock.withLock { tasks.removeValue(forKey: id) }
        task?.cancel()
    }

    func progress(_ id: String) -> Double? {
        lock.withLock { tasks[id]?.progress.fractionCompleted }
    }

    /// Re-attaches to downloads still running (the sessions outlive the app), and reports their ids.
    func restore(_ completion: @escaping @Sendable (Set<String>) -> Void) {
        let group = DispatchGroup()
        let found = LiveIDs()
        let sessions: [URLSession] = [hlsSession, fileSession]
        for session in sessions {
            group.enter()
            session.getAllTasks { [weak self] running in
                for task in running where task.state == .running || task.state == .suspended {
                    guard let id = task.taskDescription else { continue }
                    self?.lock.withLock { self?.tasks[id] = task }
                    found.insert(id)
                }
                group.leave()
            }
        }
        group.notify(queue: .global()) { completion(found.all) }
    }

    // MARK: AVAssetDownloadDelegate

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let id = assetDownloadTask.taskDescription else { return }
        lock.withLock { hlsLocations[id] = location }
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = assetDownloadTask.taskDescription else { return }
        lock.withLock { hlsLocations[id] = location }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let result: Result<String, DownloadError>
        if (200..<300).contains(status) {
            let name = DownloadPaths.fileName(for: id, extension: "mp4")
            let destination = DownloadPaths.folder.appending(path: name)
            do {
                try FileManager.default.createDirectory(at: DownloadPaths.folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                result = .success(name)
            } catch {
                result = .failure(DownloadError(message: error.localizedDescription))
            }
        } else {
            result = .failure(DownloadError(message: "The server answered HTTP \(status)."))
        }
        lock.withLock { fileResults[id] = result }
    }

    // MARK: Completion (both sessions)

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let id = task.taskDescription else { return }
        if let error, (error as? URLError)?.code == .cancelled { return } // removed, or moved to another mirror
        let (location, fileResult) = lock.withLock { () -> (URL?, Result<String, DownloadError>?) in
            if tasks[id] === task { tasks[id] = nil }
            return (hlsLocations.removeValue(forKey: id), fileResults.removeValue(forKey: id))
        }
        if let error {
            onEvent?(id, .failed(error.localizedDescription))
            return
        }
        if task is AVAssetDownloadTask {
            guard let location else {
                onEvent?(id, .failed("The download didn't produce a file."))
                return
            }
            let home = NSHomeDirectory()
            let path = location.path()
            let relative = path.hasPrefix(home) ? String(path.dropFirst(home.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                                                : location.relativePath
            onEvent?(id, .finished(location: relative, bytes: DownloadPaths.size(of: location)))
        } else {
            switch fileResult {
            case .success(let name)?:
                onEvent?(id, .finished(location: name, bytes: DownloadPaths.size(of: DownloadPaths.folder.appending(path: name))))
            case .failure(let failure)?:
                onEvent?(id, .failed(failure.message))
            case nil:
                onEvent?(id, .failed("The download didn't produce a file."))
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier
        Task { @MainActor in AppDelegate.finishBackgroundEvents(identifier) }
    }
}

/// Ids collected from the sessions' task lists (filled on their queues).
nonisolated private final class LiveIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var ids = Set<String>()
    func insert(_ id: String) { _ = lock.withLock { ids.insert(id) } }
    var all: Set<String> { lock.withLock { ids } }
}
