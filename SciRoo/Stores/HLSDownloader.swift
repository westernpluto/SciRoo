import Foundation
import Network

/// SciRoo's own HLS downloader. AVFoundation's (AVAssetDownloadURLSession) asks for as many
/// segments at once as it likes and gives up at the first refusal, so servers that limit how
/// fast they're asked ("HTTP 429: too many requests") stopped downloads dead. This one:
/// - fetches a few files at once (`DownloadPace`): fewer, after a pause, when the server says
///   to slow down; more while it keeps up
/// - tries each file again after the server's `Retry-After`, or a growing wait (`DownloadRetry`)
/// - fetches the stream again when its signed links expire, keeping what's done
/// - waits out the network going away
/// - keeps every file it finishes (and its plan, `job.json`), so a pause, a crash or a
///   relaunch carries on where it stopped
///
/// What it saves is plain files (playlists, segments, keys) in the download's folder, which
/// `LocalStreamServer` serves to the player.
final class HLSDownloader {
    /// How a download's going, for its progress bar and status line.
    nonisolated struct Snapshot: Equatable, Sendable {
        var fraction: Double
        var bytes: Int64
        /// What it'll likely come to.
        var estimate: Int64?
        /// Bytes a second, lately.
        var rate: Double?
        /// What it's waiting for, when it is.
        var status: String?
    }

    enum Outcome {
        /// `location`: the playlist to open, within the downloads folder.
        case finished(location: String, bytes: Int64)
        case failed(String)
    }

    /// The stream again, freshly signed: for a download whose links expired, or one carried on
    /// after a relaunch without its plan.
    typealias Refresh = () async throws -> StreamInfo

    /// Only for tests: just the first this many segments.
    static var segmentLimit: Int?

    var onOutcome: ((String, Outcome) -> Void)?

    private struct Job {
        let id: String
        let folder: URL
        let mode: AudioMode
        let preferredHeight: Int
        let refresh: Refresh
        var plan: HLSDownloadPlan?
        var headers: [String: String] = [:]
        /// Bumped when the plan's replaced: answers for the old one are dropped.
        var generation = 0
        var tries: [Int: Int] = [:]
        var notBefore: [Int: Date] = [:]
        var running: Set<Int> = []
        var refreshes = 0
        var speed = DownloadSpeed()
        var status: String?
        var runner: Task<Void, Never>?
        var savedAt = Date.distantPast
    }

    /// What's kept on disk with a download's files, to carry on from.
    private nonisolated struct Saved: Codable, Sendable {
        var plan: HLSDownloadPlan
        var headers: [String: String]
    }

    private var jobs: [String: Job] = [:]
    private var pace = DownloadPace()
    private let session: URLSession
    private let monitor = NWPathMonitor()
    private(set) var online = true

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        configuration.httpMaximumConnectionsPerHost = DownloadPace.most
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        Self.watch(monitor) { [weak self] up in
            Task { @MainActor in self?.online = up }
        }
    }

    /// Network changes, reported from the monitor's own queue.
    private nonisolated static func watch(_ monitor: NWPathMonitor, _ report: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in report(path.status == .satisfied) }
        monitor.start(queue: DispatchQueue(label: "dev.sciroo.downloads.network"))
    }

    // MARK: Starting and stopping

    /// Starts (or carries on) a download into `folder` (in the downloads folder): from what's
    /// saved there if it's been started before, else from `info` (or a fresh copy of the stream).
    func start(id: String, folder: String, info: StreamInfo?, mode: AudioMode, preferredHeight: Int, refresh: @escaping Refresh) {
        guard jobs[id]?.runner == nil else { return }
        let url = DownloadPaths.folder.appending(path: folder, directoryHint: .isDirectory)
        var job = jobs[id] ?? Job(id: id, folder: url, mode: mode, preferredHeight: preferredHeight, refresh: refresh)
        job.status = "Starting…"
        job.runner = Task { [weak self] in await self?.run(id, info: info) }
        jobs[id] = job
    }

    /// Stops it, keeping what's done (and its plan) to carry on from.
    func pause(_ id: String) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        job.runner?.cancel()
        if let plan = job.plan { save(Saved(plan: plan, headers: job.headers), in: job.folder) }
    }

    func pauseAll() {
        for id in Array(jobs.keys) { pause(id) }
    }

    /// Stops it for good (its folder's removed by the store).
    func cancel(_ id: String) {
        jobs.removeValue(forKey: id)?.runner?.cancel()
    }

    func isRunning(_ id: String) -> Bool { jobs[id]?.runner != nil }

    func snapshot(_ id: String) -> Snapshot? {
        guard let job = jobs[id] else { return nil }
        let plan = job.plan
        return Snapshot(fraction: plan?.fraction ?? 0, bytes: plan?.bytes ?? 0, estimate: plan?.estimatedBytes,
                        rate: job.speed.rate(), status: job.status)
    }

    // MARK: Running

    private func run(_ id: String, info: StreamInfo?) async {
        do {
            try await prepare(id, info: info)
            await download(id)
            guard !Task.isCancelled, let job = jobs[id], let plan = job.plan else { return }
            guard plan.isComplete else { return } // failed (reported) or stopped
            // what's left of interrupted fetches, and the plan, aren't needed any more
            let leftovers = (try? FileManager.default.contentsOfDirectory(at: job.folder, includingPropertiesForKeys: nil)) ?? []
            for file in leftovers where file.pathExtension == "part" || file.lastPathComponent == "job.json" {
                try? FileManager.default.removeItem(at: file)
            }
            jobs[id] = nil
            onOutcome?(id, .finished(location: "\(job.folder.lastPathComponent)/\(plan.entry)", bytes: plan.bytes))
        } catch is CancellationError {
            // paused or removed
        } catch {
            guard !Task.isCancelled, jobs[id] != nil else { return }
            fail(id, Self.message(for: error))
        }
    }

    /// The plan: the one saved with the files when there is one, else made from the stream.
    private func prepare(_ id: String, info: StreamInfo?) async throws {
        guard let job = jobs[id] else { throw CancellationError() }
        try FileManager.default.createDirectory(at: job.folder, withIntermediateDirectories: true)
        if job.plan != nil { return }
        if let data = try? Data(contentsOf: job.folder.appending(path: "job.json")),
           let saved = try? JSONDecoder().decode(Saved.self, from: data), Self.segmentLimit == nil {
            jobs[id]?.plan = saved.plan
            jobs[id]?.headers = saved.headers
            return
        }
        jobs[id]?.status = "Reading the stream…"
        let stream: StreamInfo
        if let info { stream = info } else { stream = try await job.refresh() }
        let plan = try await makePlan(stream, mode: job.mode, preferredHeight: job.preferredHeight)
        guard jobs[id] != nil, !Task.isCancelled else { throw CancellationError() }
        jobs[id]?.plan = plan
        jobs[id]?.headers = stream.httpHeaders
        jobs[id]?.status = nil
        try write(plan, into: job.folder)
        save(Saved(plan: plan, headers: stream.httpHeaders), in: job.folder)
    }

    private func makePlan(_ info: StreamInfo, mode: AudioMode, preferredHeight: Int) async throws -> HLSDownloadPlan {
        let headers = info.httpHeaders
        let first = try await text(info.master, headers: headers)
        let choice = try HLSDownloadPlan.choose(first, url: info.master, preferredHeight: preferredHeight, mode: mode)
        let video = choice.video == info.master ? first : try await text(choice.video, headers: headers)
        var audio: String?
        if let audioURL = choice.audio { audio = try await text(audioURL, headers: headers) }
        var plan = try HLSDownloadPlan.plan(choice: choice, video: video, audio: audio)
        if let limit = Self.segmentLimit { plan = plan.truncated(toSegments: limit) }
        return plan
    }

    /// A playlist's text, asking again (politely) while the server's busy.
    private func text(_ url: URL, headers: [String: String]) async throws -> String {
        var attempt = 0
        while true {
            attempt += 1
            let fetched = await Self.fetch(url, range: nil, headers: headers, session: session)
            switch DownloadRetry.verdict(status: fetched.status, error: fetched.error, retryAfter: fetched.retryAfter,
                                         attempt: attempt, jitter: .random(in: 0...1)) {
            case .done:
                guard let data = fetched.data, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
                else { throw HLSDownloadPlan.Problem.notAPlaylist }
                return text
            case .retry(let after, _):
                try await Task.sleep(for: .seconds(after))
            case .offline:
                try await Task.sleep(for: .seconds(2))
                attempt -= 1
            case .refresh:
                throw DownloadFailure(message: "The stream's link stopped working (HTTP \(fetched.status ?? 0)).")
            case .fail(let message):
                throw DownloadFailure(message: message)
            }
        }
    }

    /// Fetches what's left, a few at a time, until it's all done, it fails or it's stopped.
    private func download(_ id: String) async {
        await withTaskGroup(of: (index: Int, generation: Int, result: Transfer).self) { group in
            var inFlight = 0
            while !Task.isCancelled {
                guard let job = jobs[id], let plan = job.plan else { break }
                if plan.isComplete, inFlight == 0 { break }
                let now = Date.now
                if online, pace.wait(now: now) == 0 {
                    while inFlight < pace.limit, let index = nextPart(id, now: now) {
                        let part = plan.parts[index], folder = job.folder, headers = job.headers
                        let generation = job.generation, session = self.session
                        jobs[id]?.running.insert(index)
                        group.addTask {
                            let result = await HLSDownloader.transfer(part, into: folder, generation: generation,
                                                                      headers: headers, session: session)
                            return (index, generation, result)
                        }
                        inFlight += 1
                    }
                }
                if inFlight == 0 {
                    // nothing under way: wait for the server's pause, a retry's time or the network
                    describeWait(id, now: now)
                    try? await Task.sleep(for: .seconds(min(max(nextWake(id, now: now), 0.25), 2)))
                    continue
                }
                guard let answer = await group.next() else { continue }
                inFlight -= 1
                await handle(id, answer.index, generation: answer.generation, answer.result)
                if jobs[id] == nil { break } // failed
            }
            group.cancelAll()
        }
    }

    /// The first file not done, not under way, and not waiting for a retry.
    private func nextPart(_ id: String, now: Date) -> Int? {
        guard let job = jobs[id], let plan = job.plan else { return nil }
        return plan.parts.indices.first { index in
            !plan.parts[index].done && !job.running.contains(index) && (job.notBefore[index] ?? .distantPast) <= now
        }
    }

    /// Seconds until something may start.
    private func nextWake(_ id: String, now: Date) -> TimeInterval {
        guard let job = jobs[id], let plan = job.plan else { return 1 }
        let retries = plan.parts.indices.filter { !plan.parts[$0].done }.compactMap { job.notBefore[$0]?.timeIntervalSince(now) }
        return max(pace.wait(now: now), retries.min() ?? 0)
    }

    private func describeWait(_ id: String, now: Date) {
        if !online {
            jobs[id]?.status = "Waiting for the network…"
        } else if pace.wait(now: now) > 0 {
            jobs[id]?.status = "The server asked to slow down: carrying on in \(Int(pace.wait(now: now).rounded(.up))) s"
        }
    }

    private func handle(_ id: String, _ index: Int, generation: Int, _ result: Transfer) async {
        guard var job = jobs[id] else { return }
        job.running.remove(index)
        jobs[id] = job
        guard generation == job.generation, var plan = job.plan, plan.parts.indices.contains(index) else {
            if let temporary = result.temporary { try? FileManager.default.removeItem(at: temporary) }
            return
        }
        if result.error == .cancelled { return } // stopped
        let attempt = (job.tries[index] ?? 0) + 1
        let verdict = DownloadRetry.verdict(status: result.status, error: result.error, retryAfter: result.retryAfter,
                                            attempt: attempt, jitter: .random(in: 0...1))
        switch verdict {
        case .done:
            let destination = job.folder.appending(path: plan.parts[index].file)
            do {
                guard let temporary = result.temporary else { throw DownloadFailure(message: "Nothing came.") }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
            } catch {
                fail(id, "Couldn't save the download: \(error.localizedDescription)")
                return
            }
            plan.parts[index].done = true
            plan.parts[index].bytes = result.bytes
            jobs[id]?.plan = plan
            jobs[id]?.tries[index] = nil
            jobs[id]?.notBefore[index] = nil
            jobs[id]?.speed.add(result.bytes)
            jobs[id]?.status = nil
            pace.succeeded()
            if Date.now.timeIntervalSince(job.savedAt) > 3 {
                jobs[id]?.savedAt = .now
                save(Saved(plan: plan, headers: job.headers), in: job.folder)
            }
        case .retry(let after, let slowDown):
            jobs[id]?.tries[index] = attempt
            jobs[id]?.notBefore[index] = Date.now.addingTimeInterval(after)
            if slowDown {
                pace.slowDown(for: after)
                jobs[id]?.status = "The server asked to slow down: carrying on in \(Int(after.rounded(.up))) s"
            } else {
                jobs[id]?.status = "Connection trouble: trying again…"
            }
        case .offline:
            jobs[id]?.notBefore[index] = Date.now.addingTimeInterval(2)
            jobs[id]?.status = "Waiting for the network…"
        case .refresh:
            guard job.refreshes < 2 else {
                fail(id, "The video's links stopped working (HTTP \(result.status ?? 0)). Start it again to carry on.")
                return
            }
            await refresh(id)
        case .fail(let message):
            fail(id, message)
        }
    }

    /// Signed links expire: fetches the stream again and carries on with what's done.
    private func refresh(_ id: String) async {
        guard let job = jobs[id] else { return }
        jobs[id]?.status = "Fetching the stream again…"
        do {
            let info = try await job.refresh()
            var plan = try await makePlan(info, mode: job.mode, preferredHeight: job.preferredHeight)
            if let old = jobs[id]?.plan { plan.resume(from: old) }
            guard jobs[id] != nil else { return }
            jobs[id]?.plan = plan
            jobs[id]?.headers = info.httpHeaders
            jobs[id]?.generation += 1
            jobs[id]?.tries = [:]
            jobs[id]?.notBefore = [:]
            jobs[id]?.running = []
            jobs[id]?.refreshes += 1
            jobs[id]?.status = nil
            try write(plan, into: job.folder)
            save(Saved(plan: plan, headers: info.httpHeaders), in: job.folder)
        } catch {
            guard jobs[id] != nil, !Task.isCancelled else { return }
            fail(id, Self.message(for: error))
        }
    }

    private func fail(_ id: String, _ message: String) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        job.runner?.cancel()
        if let plan = job.plan { save(Saved(plan: plan, headers: job.headers), in: job.folder) }
        onOutcome?(id, .failed(message))
    }

    // MARK: Files

    private func write(_ plan: HLSDownloadPlan, into folder: URL) throws {
        for (name, text) in plan.playlists {
            try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
    }

    private func save(_ saved: Saved, in folder: URL) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: folder.appending(path: "job.json"), options: .atomic)
    }

    private static func message(for error: Error) -> String {
        if let failure = error as? DownloadFailure { return failure.message }
        if let problem = error as? HLSDownloadPlan.Problem { return problem.message }
        return ProviderError(error).localizedDescription
    }

    // MARK: Fetching (off the main actor)

    nonisolated struct DownloadFailure: Error { let message: String }

    nonisolated struct Fetched: Sendable {
        var status: Int?
        var error: URLError.Code?
        var retryAfter: String?
        var data: Data?
    }

    nonisolated struct Transfer: Sendable {
        var status: Int?
        var error: URLError.Code?
        var retryAfter: String?
        /// Where it was saved, until it's accepted.
        var temporary: URL?
        var bytes: Int64 = 0
    }

    @concurrent
    private nonisolated static func fetch(_ url: URL, range: HLSDownloadPlan.ByteRange?, headers: [String: String],
                                          session: URLSession) async -> Fetched {
        var request = URLRequest(url: url)
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let range { request.setValue(range.header, forHTTPHeaderField: "Range") }
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            return Fetched(status: http?.statusCode ?? 200, error: nil,
                           retryAfter: http?.value(forHTTPHeaderField: "Retry-After"), data: data)
        } catch let error as URLError {
            return Fetched(status: nil, error: error.code, retryAfter: nil, data: nil)
        } catch is CancellationError {
            return Fetched(status: nil, error: .cancelled, retryAfter: nil, data: nil)
        } catch {
            return Fetched(status: nil, error: .unknown, retryAfter: nil, data: nil)
        }
    }

    /// One file fetched and saved beside its final name (accepted, and moved there, by `handle`).
    @concurrent
    private nonisolated static func transfer(_ part: HLSDownloadPlan.Part, into folder: URL, generation: Int,
                                             headers: [String: String], session: URLSession) async -> Transfer {
        let fetched = await fetch(part.url, range: part.range, headers: headers, session: session)
        var transfer = Transfer(status: fetched.status, error: fetched.error, retryAfter: fetched.retryAfter)
        guard let status = fetched.status, (200..<300).contains(status), var data = fetched.data else { return transfer }
        // a server that ignored the range sent the whole file: keep just the range
        if let range = part.range, status == 200, Int64(data.count) > range.length {
            let start = Int(min(range.offset, Int64(data.count))), end = Int(min(range.offset + range.length, Int64(data.count)))
            data = data.subdata(in: start..<end)
        }
        // a web page where video should be (a block or a challenge): its link's no good
        if part.duration > 0, Self.looksLikeAPage(data) {
            transfer.status = 403
            return transfer
        }
        // a transport stream disguised as a picture: just its packets (see `TransportStream`)
        // and its audio's timestamps evened out (see `TransportStream.prepared`)
        if part.file.hasSuffix(".ts") { data = TransportStream.prepared(data) }
        let temporary = folder.appending(path: "\(part.file).g\(generation).part")
        do {
            try data.write(to: temporary, options: .atomic)
            transfer.temporary = temporary
            transfer.bytes = Int64(data.count)
        } catch {
            transfer.status = nil
            transfer.error = .cannotWriteToFile
        }
        return transfer
    }

    private nonisolated static func looksLikeAPage(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(256), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }
}
