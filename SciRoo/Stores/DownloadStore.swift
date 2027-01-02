import Foundation
import Observation

/// Downloads for watching offline, one at a time in the order you asked for them (so the
/// first finishes first, and a server isn't asked for several episodes at once).
///
/// HLS streams (hianime, Miruro) go through SciRoo's own downloader (`HLSDownloader`), which
/// paces itself to what the server allows and saves plain files; MP4s (AnimeHeaven, AnimeGG)
/// through a background URLSession. Both carry on where they stopped after a pause, a lost
/// connection or a relaunch, and iOS is asked to let them finish in the background
/// (`DownloadBackground`). Each download also saves the subtitles and the skip times, so an
/// episode plays fully offline. A downloaded episode always plays from the download.
@Observable
final class DownloadStore {
    static let shared = DownloadStore()

    private(set) var items: [String: DownloadItem] = [:]
    /// Live progress of the downloads under way, kept apart from `items` so that its ticks
    /// (every second) redraw only the progress bars, not every view and open menu that reads
    /// a download's state.
    private(set) var liveProgress: [String: Double] = [:]
    /// How the download under way is going: its size, its speed, what it's waiting for.
    private(set) var liveDetail: [String: LiveDetail] = [:]

    nonisolated struct LiveDetail: Equatable, Sendable {
        var bytes: Int64 = 0
        /// What it'll likely come to.
        var total: Int64?
        /// Bytes a second, lately.
        var rate: Double?
        var status: String?
    }

    @ObservationIgnored private let files = DownloadEngine()
    @ObservationIgnored private let streams = HLSDownloader()
    @ObservationIgnored let background = DownloadBackground()
    @ObservationIgnored private var poller: Task<Void, Never>?
    /// A file download's other mirrors, still to try (in memory only: after a relaunch an
    /// interrupted download is started again from the top).
    @ObservationIgnored private var mirrors: [String: [(url: URL, headers: [String: String])]] = [:]
    /// The address a file download is fetching, for a retry.
    @ObservationIgnored private var current: [String: (url: URL, headers: [String: String])] = [:]
    /// Tries of a file download's current address.
    @ObservationIgnored private var tries: [String: Int] = [:]
    /// What a paused file download had (to carry on rather than start over).
    @ObservationIgnored private var resumeData: [String: Data] = [:]
    @ObservationIgnored private var fileSpeed: [String: DownloadSpeed] = [:]
    @ObservationIgnored private var lastBytes: [String: Int64] = [:]
    /// When each file download last moved: one that sits still is moved to the next mirror.
    @ObservationIgnored private var lastMoved: [String: (progress: Double, date: Date)] = [:]
    /// iOS ended SciRoo's time in the background: the stream downloads wait for it to be open.
    @ObservationIgnored private var heldInBackground = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// How long a file download may sit still before the next mirror is tried.
    static let stallLimit: TimeInterval = 30

    init() {
        if let data = try? Data(contentsOf: DownloadPaths.catalog),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        // finished downloads wrongly marked gone are finished again
        for (id, item) in items where item.isRecoverable(fileExists: { FileManager.default.fileExists(atPath: $0.filePath) }) {
            items[id]?.state = .finished
            items[id]?.progress = 1
            items[id]?.message = nil
        }
        // a placeholder clip saved as the episode goes, ready to be downloaded again
        for (id, item) in items where item.isPlaceholder {
            if let url = item.fileURL { try? FileManager.default.removeItem(at: url) }
            items[id]?.state = .failed
            items[id]?.progress = 0
            items[id]?.bytes = 0
            items[id]?.location = nil
            items[id]?.message = "AnimeHeaven sent a short placeholder, not the episode. Download it again."
            scheduleSave()
        }
        files.onEvent = { id, event in
            Task { @MainActor in DownloadStore.shared.handle(id, event) }
        }
        streams.onOutcome = { [weak self] id, outcome in self?.handle(id, outcome) }
        background.onExpire = { [weak self] in self?.holdInBackground() }
        background.onForeground = { [weak self] in self?.carryOnInForeground() }
        background.onBackground = { [weak self] in
            if self?.items.values.contains(where: { $0.state == .downloading }) == true { self?.background.holdOn() }
        }
        files.restore { live in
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

    /// How far a download has got: its live progress while it's under way.
    func progress(of item: DownloadItem) -> Double {
        liveProgress[item.id] ?? item.progress
    }

    /// Where it stands in the queue (1: next), while it waits.
    func place(of item: DownloadItem) -> Int? {
        guard item.state == .queued else { return nil }
        return queue.firstIndex { $0.id == item.id }.map { $0 + 1 }
    }

    private var queue: [DownloadItem] {
        items.values.filter { $0.state == .queued }.sorted { $0.added < $1.added }
    }

    /// The episode as a local stream, if it's downloaded (and still on disk).
    func localStream(for anime: Anime, episode: Episode, mode: AudioMode) async -> (info: StreamInfo, skips: [AniSkip.Interval])? {
        guard let item = item(anime, episode, mode), item.state == .finished, let url = item.fileURL else { return nil }
        guard FileManager.default.fileExists(atPath: url.filePath) else {
            items[item.id]?.state = .failed
            items[item.id]?.message = "The file is gone (removed to free space?)."
            scheduleSave()
            return nil
        }
        var master = url
        if item.kind == .stream {
            // AVPlayer opens HLS over HTTP only: the download's served on the phone's loopback
            guard let location = item.location, let served = await LocalStreamServer.shared.url(for: location) else { return nil }
            master = served
        }
        let subtitles = item.subtitleURL.flatMap { FileManager.default.fileExists(atPath: $0.filePath) ? $0 : nil }
            .map { [SubtitleTrack(label: "English", url: $0, isDefault: true)] } ?? []
        var info = StreamInfo(master: master, variants: [], referer: "", subtitles: subtitles,
                              malID: anime.malID, source: item.source, server: "Downloaded")
        info.offline = true
        return (info, item.skips)
    }

    // MARK: Changing

    /// Downloads it (after any downloads before it), or tries again one that failed, carrying
    /// on from where it got to.
    func download(_ episode: Episode, of anime: Anime, mode: AudioMode) {
        let id = DownloadItem.id(anime, episode.number, mode)
        if let existing = items[id] {
            // it's there after all: nothing to download
            if existing.isRecoverable(fileExists: { FileManager.default.fileExists(atPath: $0.filePath) }) {
                items[id]?.state = .finished
                items[id]?.progress = 1
                items[id]?.message = nil
                scheduleSave()
                return
            }
            switch existing.state {
            case .failed, .paused:
                items[id]?.state = .queued
                items[id]?.message = nil
            case .queued, .downloading, .finished:
                return
            }
        } else {
            items[id] = DownloadItem(id: id, anime: anime, episode: episode, mode: mode, source: episode.source)
        }
        scheduleSave()
        askToFinishInBackground()
        pump()
    }

    /// Stops it, keeping what's done; `resume` carries on from there.
    func pause(_ id: String) {
        guard let item = items[id], item.state == .downloading || item.state == .queued else { return }
        if item.state == .downloading {
            streams.pause(id)
            if item.kind == .file {
                files.pause(id) { data in
                    Task { @MainActor in DownloadStore.shared.resumeData[id] = data }
                }
            }
        }
        items[id]?.state = .paused
        items[id]?.progress = progress(of: item)
        liveDetail[id] = nil
        scheduleSave()
        pump()
    }

    func resume(_ id: String) {
        guard items[id]?.state == .paused else { return }
        items[id]?.state = .queued
        scheduleSave()
        askToFinishInBackground()
        pump()
    }

    func remove(_ id: String) {
        guard let item = items.removeValue(forKey: id) else { return }
        liveProgress[id] = nil
        liveDetail[id] = nil
        files.cancel(id)
        streams.cancel(id)
        forget(id)
        var leftovers = [item.subtitleURL, DownloadPaths.folder.appending(path: item.streamFolder)]
        if item.kind != .stream { leftovers.append(item.fileURL) }
        for url in leftovers.compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
        scheduleSave()
        pump()
    }

    func removeAll() {
        for id in Array(items.keys) { remove(id) }
    }

    // MARK: The queue

    /// Starts the next waiting download when none is under way.
    private func pump() {
        defer { finishBackgroundIfIdle() }
        guard !heldInBackground, !items.values.contains(where: { $0.state == .downloading }),
              let next = queue.first
        else { return }
        items[next.id]?.state = .downloading
        items[next.id]?.message = nil
        liveDetail[next.id] = LiveDetail(status: "Starting…")
        scheduleSave()
        startPolling()
        Task { await start(next.id) }
    }

    private func start(_ id: String) async {
        guard let item = items[id] else { return }
        let preferred = UserDefaults.standard.integer(forKey: Prefs.preferredQuality)
        let (episode, anime, mode) = (item.episode, item.anime, item.mode)
        let refresh: HLSDownloader.Refresh = { try await Catalog.stream(for: episode, of: anime, mode: mode, fresh: true) }

        // a stream download started before carries on from its saved plan, without asking again
        let saved = DownloadPaths.folder.appending(path: item.streamFolder).appending(path: "job.json")
        if item.kind == .stream, FileManager.default.fileExists(atPath: saved.filePath) {
            streams.start(id: id, folder: item.streamFolder, info: nil, mode: mode, preferredHeight: preferred, refresh: refresh)
            await saveExtras(id, info: nil)
            return
        }
        if item.kind == .file, let data = resumeData.removeValue(forKey: id) {
            files.resume(id: id, data: data)
            return
        }
        do {
            let info = try await Catalog.stream(for: episode, of: anime, mode: mode, fresh: true)
            guard items[id]?.state == .downloading else { return } // paused or removed meanwhile
            items[id]?.source = info.source
            if DownloadPlan.isHLS(info) {
                items[id]?.kind = .stream
                streams.start(id: id, folder: item.streamFolder, info: info, mode: mode, preferredHeight: preferred, refresh: refresh)
            } else {
                items[id]?.kind = .file
                let variant = DownloadPlan.variant(info.variants, preferred: preferred)
                let address = (url: variant?.url ?? info.master, headers: info.httpHeaders)
                current[id] = address
                tries[id] = 0
                mirrors[id] = info.fallbacks.map { (url: $0.variants.first?.url ?? $0.master, headers: $0.httpHeaders) }
                lastMoved[id] = (0, .now)
                files.startFile(id: id, url: address.url, headers: address.headers)
            }
            scheduleSave()
            await saveExtras(id, info: info)
        } catch {
            guard items[id]?.state == .downloading else { return }
            finish(id, failure: ProviderError(error).localizedDescription)
        }
    }

    /// Subtitles and skip times, so the episode plays fully offline (once).
    private func saveExtras(_ id: String, info: StreamInfo?) async {
        guard let item = items[id], item.subtitleFile == nil || item.skips.isEmpty else { return }
        var stream = info
        if stream == nil { stream = try? await Catalog.stream(for: item.episode, of: item.anime, mode: item.mode) }
        guard let stream else { return }
        async let subtitle = Self.subtitle(item, info: stream)
        async let skips = Self.skipTimes(item.skips, info: stream, anime: item.anime, episode: item.episode)
        let (subtitleFile, intervals) = await (subtitle, skips)
        guard items[id] != nil else { return }
        items[id]?.subtitleFile = subtitleFile
        items[id]?.skips = intervals
        scheduleSave()
    }

    /// The saved subtitles' file, saving them if they aren't yet.
    @concurrent
    private static func subtitle(_ item: DownloadItem, info: StreamInfo) async -> String? {
        if let saved = item.subtitleFile { return saved }
        return await saveSubtitle(info, for: item)
    }

    @concurrent
    private static func skipTimes(_ saved: [AniSkip.Interval], info: StreamInfo, anime: Anime, episode: Episode) async -> [AniSkip.Interval] {
        if !saved.isEmpty { return saved }
        return await skipTimes(info: info, anime: anime, episode: episode)
    }

    /// The subtitles the player would show (see `Subtitles`): their styled file when there is
    /// one, else as they came.
    @concurrent
    private static func saveSubtitle(_ info: StreamInfo, for item: DownloadItem) async -> String? {
        let found = await Subtitles.find(for: info)
        guard let track = found.track else { return nil }
        var body = found.body.isEmpty ? Subtitles.webVTT(found.cues) : found.body
        if !Subtitles.isASS(body), let styled = await Catalog.styledSubtitles(like: found.cues, as: track, for: info, episode: item.episode,
                                                                              of: item.anime, mode: item.mode) {
            body = styled.body
        }
        return write(subtitles: body, id: item.id)
    }

    /// The styled file found while a download played (one saved before the app looked for it):
    /// its subtitles from now on, offline too.
    func keepSubtitles(_ body: String, for anime: Anime, episode: Episode, mode: AudioMode) {
        guard let item = item(anime, episode, mode), item.state == .finished, let name = Self.write(subtitles: body, id: item.id) else { return }
        if let old = item.subtitleURL, item.subtitleFile != name { try? FileManager.default.removeItem(at: old) }
        items[item.id]?.subtitleFile = name
        scheduleSave()
    }

    private nonisolated static func write(subtitles body: String, id: String) -> String? {
        let name = DownloadPaths.fileName(for: id, extension: Subtitles.isASS(body) ? "ass" : "vtt")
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

    // MARK: How they end

    private func handle(_ id: String, _ outcome: HLSDownloader.Outcome) {
        guard items[id]?.state == .downloading else { return }
        switch outcome {
        case .finished(let location, let bytes): finish(id, location: location, bytes: bytes)
        case .failed(let message): finish(id, failure: message)
        }
    }

    private func handle(_ id: String, _ event: DownloadEngine.Event) {
        guard items[id]?.state == .downloading else { return }
        switch event {
        case .finished(let location, let bytes):
            finish(id, location: location, bytes: bytes)
        case .failed(let message, let details):
            let attempt = (tries[id] ?? 0) + 1
            tries[id] = attempt
            switch DownloadRetry.verdict(status: details.status, error: details.error, retryAfter: details.retryAfter,
                                         attempt: attempt, jitter: .random(in: 0...1)) {
            case .retry(let after, let slowDown):
                liveDetail[id]?.status = slowDown ? "The server asked to slow down: carrying on in \(Int(after.rounded(.up))) s"
                                                  : "Connection trouble: trying again…"
                retryFile(id, after: after, resumeData: details.resumeData)
            case .offline:
                liveDetail[id]?.status = "Waiting for the network…"
                tries[id] = attempt - 1
                retryFile(id, after: 3, resumeData: details.resumeData)
            case .done, .refresh, .fail:
                if tryNextMirror(id) { return }
                finish(id, failure: message)
            }
        }
    }

    private func retryFile(_ id: String, after seconds: TimeInterval, resumeData: Data?) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard let item = items[id], item.state == .downloading, let address = current[id] else { return }
            lastMoved[id] = (progress(of: item), .now)
            if let resumeData {
                files.resume(id: id, data: resumeData)
            } else {
                files.startFile(id: id, url: address.url, headers: address.headers)
            }
        }
    }

    private func finish(_ id: String, location: String, bytes: Int64) {
        forget(id)
        items[id]?.location = location
        items[id]?.bytes = bytes
        items[id]?.progress = 1
        items[id]?.state = .finished
        items[id]?.message = nil
        liveProgress[id] = nil
        liveDetail[id] = nil
        scheduleSave()
        pump()
    }

    private func finish(_ id: String, failure message: String) {
        forget(id)
        if let item = items[id] { items[id]?.progress = progress(of: item) }
        items[id]?.state = .failed
        items[id]?.message = message
        liveProgress[id] = nil
        liveDetail[id] = nil
        scheduleSave()
        pump()
    }

    private func forget(_ id: String) {
        mirrors[id] = nil
        current[id] = nil
        tries[id] = nil
        lastMoved[id] = nil
        fileSpeed[id] = nil
        lastBytes[id] = nil
    }

    /// Moves a file download that failed or stalled to its next mirror. False when there's none.
    private func tryNextMirror(_ id: String) -> Bool {
        guard items[id]?.kind == .file, var remaining = mirrors[id], !remaining.isEmpty else { return false }
        let next = remaining.removeFirst()
        mirrors[id] = remaining
        current[id] = next
        tries[id] = 0
        files.cancel(id)
        files.startFile(id: id, url: next.url, headers: next.headers)
        items[id]?.progress = 0
        liveProgress[id] = 0
        liveDetail[id] = LiveDetail(status: "Trying another server…")
        items[id]?.message = nil
        lastMoved[id] = (0, .now)
        startPolling()
        return true
    }

    // MARK: Launch, background and foreground

    /// After launch: downloads that were under way carry on (an MP4 still downloading in the
    /// background keeps going; the rest start again from what they'd saved).
    private func reconcile(_ live: Set<String>) {
        for (id, item) in items where item.state == .downloading && !(item.kind == .file && live.contains(id)) && !streams.isRunning(id) {
            items[id]?.state = .queued
        }
        if !live.isEmpty { startPolling() }
        scheduleSave()
        askToFinishInBackground()
        pump()
    }

    private func askToFinishInBackground() {
        let pending = items.values.filter { $0.state == .queued || $0.state == .downloading }
        guard !pending.isEmpty else { return }
        background.begin(title: pending.count == 1 ? "Downloading an episode" : "Downloading \(pending.count) episodes",
                         subtitle: pending.sorted { $0.added < $1.added }.first.map { "\($0.anime.title) · Episode \($0.episode.number)" } ?? "")
    }

    private func finishBackgroundIfIdle() {
        if !items.values.contains(where: { $0.state == .queued || $0.state == .downloading }) { background.end() }
    }

    /// iOS ended SciRoo's time in the background: stream downloads pause until it's open again
    /// (an MP4 keeps going in its background session).
    private func holdInBackground() {
        heldInBackground = true
        streams.pauseAll()
        for (id, item) in items where item.state == .downloading && item.kind != .file {
            liveDetail[id]?.status = "Paused in the background: carries on when you open SciRoo"
        }
    }

    private func carryOnInForeground() {
        guard heldInBackground else { return }
        heldInBackground = false
        for (id, item) in items where item.state == .downloading && item.kind != .file && !streams.isRunning(id) {
            liveDetail[id]?.status = "Carrying on…"
            Task { await start(id) }
        }
        askToFinishInBackground()
        startPolling()
        pump()
    }

    // MARK: Progress

    private func startPolling() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while let self, !Task.isCancelled {
                let active = self.items.values.filter { $0.state == .downloading }
                if active.isEmpty { break }
                for item in active { self.poll(item) }
                self.reportToBackground()
                try? await Task.sleep(for: .seconds(1))
            }
            self?.poller = nil
        }
    }

    private func poll(_ item: DownloadItem) {
        let id = item.id
        if let snapshot = streams.snapshot(id) {
            if snapshot.fraction != liveProgress[id] { liveProgress[id] = snapshot.fraction }
            let detail = LiveDetail(bytes: snapshot.bytes, total: snapshot.estimate, rate: snapshot.rate, status: snapshot.status)
            if detail != liveDetail[id] { liveDetail[id] = detail }
            return
        }
        guard item.kind == .file, let transfer = files.progress(id) else { return }
        var speed = fileSpeed[id] ?? DownloadSpeed()
        let previous = lastBytes[id] ?? transfer.received
        if transfer.received >= previous { speed.add(transfer.received - previous) }
        fileSpeed[id] = speed
        lastBytes[id] = transfer.received
        let detail = LiveDetail(bytes: transfer.received, total: transfer.expected > 0 ? transfer.expected : nil,
                                rate: speed.rate(), status: transfer.received == 0 ? liveDetail[id]?.status : nil)
        if detail != liveDetail[id] { liveDetail[id] = detail }
        if transfer.fraction != progress(of: item) {
            liveProgress[id] = transfer.fraction
            lastMoved[id] = (transfer.fraction, .now)
        } else if let moved = lastMoved[id], Date.now.timeIntervalSince(moved.date) > Self.stallLimit, tryNextMirror(id) {
            scheduleSave()
        }
    }

    /// The queue's progress, for iOS's display of the background task.
    private func reportToBackground() {
        let pending = items.values.filter { $0.state == .queued || $0.state == .downloading }
        guard !pending.isEmpty else { return }
        let fraction = pending.reduce(0) { $0 + progress(of: $1) } / Double(pending.count)
        let active = pending.first { $0.state == .downloading }
        let subtitle = active.map { "Episode \($0.episode.number) · \(Int(progress(of: $0) * 100))%" } ?? "Waiting…"
        background.update(fraction: fraction, subtitle: pending.count > 1 ? "\(subtitle) · \(pending.count - 1) more" : subtitle)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            // the latest progress goes to disk with each download
            let snapshot = self.items.values.map { item in
                var item = item
                if let live = self.liveProgress[item.id] { item.progress = live }
                return item
            }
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

/// MP4 downloads, in a background URLSession (they carry on while SciRoo's suspended, and
/// iOS relaunches it to hand them over). Delegate callbacks arrive on a private queue;
/// results are handed to the store on the main actor. A finished file is moved out of the
/// temporary location inside the callback, as URLSession requires.
nonisolated final class DownloadEngine: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let filesSessionIdentifier = (Bundle.main.bundleIdentifier ?? "dev.sciroo.SciRoo") + ".downloads.files"

    /// Why a download didn't come, to decide whether to try again.
    struct Failure: Sendable {
        var status: Int?
        var error: URLError.Code?
        var retryAfter: String?
        /// What came so far, to carry on from.
        var resumeData: Data?
    }

    enum Event: Sendable {
        case finished(location: String, bytes: Int64)
        case failed(String, Failure)
    }

    var onEvent: (@Sendable (String, Event) -> Void)?

    private let lock = NSLock()
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var results: [String: Result<String, FileError>] = [:]
    private var session: URLSession!

    struct FileError: Error {
        let message: String
        var status: Int?
        var retryAfter: String?
    }

    override init() {
        super.init()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.filesSessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    func startFile(id: String, url: URL, headers: [String: String]) {
        var request = URLRequest(url: url)
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        register(session.downloadTask(with: request), id: id)
    }

    /// Carries on from what an earlier try fetched.
    func resume(id: String, data: Data) {
        register(session.downloadTask(withResumeData: data), id: id)
    }

    private func register(_ task: URLSessionDownloadTask, id: String) {
        task.taskDescription = id
        let previous = lock.withLock {
            defer { tasks[id] = task }
            return tasks[id]
        }
        previous?.cancel()
        task.resume()
    }

    func cancel(_ id: String) {
        lock.withLock { tasks.removeValue(forKey: id) }?.cancel()
    }

    /// Stops it, handing back what's needed to carry on.
    func pause(_ id: String, completion: @escaping @Sendable (Data?) -> Void) {
        guard let task = lock.withLock({ tasks.removeValue(forKey: id) }) else { return completion(nil) }
        task.cancel(byProducingResumeData: completion)
    }

    func progress(_ id: String) -> (fraction: Double, received: Int64, expected: Int64)? {
        lock.withLock {
            tasks[id].map { ($0.progress.fractionCompleted, $0.countOfBytesReceived, $0.countOfBytesExpectedToReceive) }
        }
    }

    /// Re-attaches to downloads still running (the session outlives the app), and reports their ids.
    func restore(_ completion: @escaping @Sendable (Set<String>) -> Void) {
        session.getAllTasks { [weak self] running in
            var found = Set<String>()
            for case let task as URLSessionDownloadTask in running where task.state == .running || task.state == .suspended {
                guard let id = task.taskDescription else { continue }
                self?.lock.withLock { self?.tasks[id] = task }
                found.insert(id)
            }
            completion(found)
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let response = downloadTask.response as? HTTPURLResponse
        let status = response?.statusCode ?? 200
        let result: Result<String, FileError>
        if (200..<300).contains(status) {
            let name = DownloadPaths.fileName(for: id, extension: "mp4")
            let destination = DownloadPaths.folder.appending(path: name)
            do {
                try FileManager.default.createDirectory(at: DownloadPaths.folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                result = .success(name)
            } catch {
                result = .failure(FileError(message: error.localizedDescription))
            }
        } else {
            result = .failure(FileError(message: "The server answered HTTP \(status).", status: status,
                                        retryAfter: response?.value(forHTTPHeaderField: "Retry-After")))
        }
        lock.withLock { results[id] = result }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let id = task.taskDescription else { return }
        let code = (error as? URLError)?.code
        // removed, paused or moved to another mirror
        if code == .cancelled { return }
        let result = lock.withLock { () -> Result<String, FileError>? in
            if tasks[id] === task { tasks[id] = nil }
            return results.removeValue(forKey: id)
        }
        if let error {
            let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            onEvent?(id, .failed(error.localizedDescription, Failure(status: nil, error: code ?? .unknown, resumeData: resumeData)))
            return
        }
        switch result {
        case .success(let name)?:
            onEvent?(id, .finished(location: name, bytes: DownloadPaths.size(of: DownloadPaths.folder.appending(path: name))))
        case .failure(let failure)?:
            onEvent?(id, .failed(failure.message, Failure(status: failure.status, retryAfter: failure.retryAfter)))
        case nil:
            onEvent?(id, .failed("The download didn't produce a file.", Failure(status: nil, error: .zeroByteResource)))
        }
    }

    #if os(iOS)
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier
        Task { @MainActor in AppDelegate.finishBackgroundEvents(identifier) }
    }
    #endif
}
