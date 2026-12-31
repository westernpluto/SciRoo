import Foundation
import Network

/// Plays downloaded streams: AVPlayer won't open an HLS playlist from a file, so the
/// downloads folder is served over HTTP on the phone's own loopback address (127.0.0.1, which
/// nothing outside the phone can reach), read-only, files only. See `LocalHTTP`.
///
/// It also hands over streams' playlists with SciRoo's subtitles added as a track (`/c/…`, see
/// `SubtitleTrackFile`), and passes on streams whose segments come disguised as pictures (`/p/…`, see
/// `DisguisedSegments`): their playlists pointed back here, their segments handed over as
/// just their packets, so AVPlayer's sound doesn't pop.
nonisolated final class LocalStreamServer: @unchecked Sendable {
    static let shared = LocalStreamServer()

    private let queue = DispatchQueue(label: "dev.sciroo.downloads.server")
    private let lock = NSLock()
    private var listener: NWListener?
    /// A listener is on its way: anyone else asking waits for it.
    private var isStarting = false
    /// Which listener is current (one that fails is replaced on the next request).
    private var generation = 0
    private var port: UInt16?
    /// The port it last had: started again, it asks for the same, so addresses already handed to
    /// a player still work.
    private var lastPort: UInt16?
    private var waiting: [CheckedContinuation<UInt16?, Never>] = []
    /// One look at a time, however many ask (the app and its player both do).
    private var checking: Task<Bool, Never>?
    /// The headers each passed-on stream's host wants, by token (one per set of headers).
    private var tokens: [String: String] = [:]
    private var tokenHeaders: [String: [String: String]] = [:]
    /// Streams handed over with a subtitle track, by number.
    private var tracked: [String: Tracked] = [:]
    private var trackedIDs: [URL: String] = [:]

    /// A stream with SciRoo's track on it: where it really is, and the lines of each copy so far.
    private struct Tracked {
        let stream: URL
        let headers: [String: String]
        var lines: [Int: (cues: [WebVTT.Cue], delay: Double)] = [:]
        var seconds: Double = 0
        /// What its clock says at the start (see `StreamClock`).
        var clock: Task<Int64, Never>?
    }

    private let fetcher: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// The port, when it's listening.
    var readyPort: UInt16? { lock.withLock { port } }

    /// A stream played through here (its disguised segments cleaned), or nil if the server
    /// isn't listening yet (it's started, for next time).
    func passedOn(_ master: URL, headers: [String: String]) -> URL? {
        guard let port = readyPort else {
            Task { _ = await start() }
            return nil
        }
        let token = lock.withLock { () -> String in
            let key = headers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
            if let known = tokens[key] { return known }
            let token = "s\(tokens.count + 1)"
            tokens[key] = token
            tokenHeaders[token] = headers
            return token
        }
        return Self.passedOnURL(master, ext: "m3u8", port: port, token: token)
    }

    // MARK: Subtitles as a track

    /// A stream (as it'd be opened otherwise) with SciRoo's subtitle track added, or nil if the
    /// server isn't listening yet. The same address each time it's asked for.
    func tracked(_ stream: URL, headers: [String: String]) -> URL? {
        guard let port = readyPort else {
            Task { _ = await start() }
            return nil
        }
        let id = lock.withLock { () -> String in
            if let known = trackedIDs[stream] { return known }
            let id = "t\(trackedIDs.count + 1)"
            trackedIDs[stream] = id
            tracked[id] = Tracked(stream: stream, headers: headers)
            return id
        }
        return URL(string: "http://127.0.0.1:\(port)/c/\(id)/master.m3u8")
    }

    /// The lines of one copy of the track, before the player's told to show it.
    func setLines(_ cues: [WebVTT.Cue], delay: Double, seconds: Double, copy: Int, for address: URL) {
        guard let id = Self.trackedID(address) else { return }
        lock.withLock {
            tracked[id]?.lines[copy] = (cues, delay)
            tracked[id]?.seconds = seconds
        }
    }

    static func trackedID(_ address: URL) -> String? {
        let parts = address.path().split(separator: "/")
        return address.host() == "127.0.0.1" && parts.count == 3 && parts[0] == "c" ? String(parts[1]) : nil
    }

    /// Whether what's playing from an address still needs this server: a stream that only had a
    /// track added comes straight from its host once it's open.
    func carries(_ url: URL) -> Bool {
        guard serves(url) else { return false }
        guard let id = Self.trackedID(url) else { return true }
        return lock.withLock { tracked[id]?.stream }.map(serves) ?? true
    }

    /// `c/<stream>/master.m3u8`, `track-<copy>.m3u8` or `track-<copy>.vtt`.
    private func answerTracked(_ request: LocalHTTP.Request, path: String, on connection: NWConnection) {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 3, let port = readyPort, let entry = lock.withLock({ tracked[parts[1]] }) else { return reply(connection, status: 404) }
        let base = "http://127.0.0.1:\(port)/c/\(parts[1])"
        let copy = Int(parts[2].drop { !$0.isNumber }.prefix { $0.isNumber })
        if parts[2] == "master.m3u8" {
            get(entry.stream, headers: entry.headers) { [weak self] data, response in
                guard let self else { return connection.cancel() }
                guard let data, let response else { return self.reply(connection, status: 502) }
                guard (200..<300).contains(response.statusCode) else { return self.reply(connection, status: response.statusCode) }
                let text = SubtitleTrackFile.master(String(decoding: data, as: UTF8.self), url: response.url ?? entry.stream) { copy in
                    URL(string: "\(base)/track-\(copy).m3u8")!
                }
                self.send(Data(text.utf8), type: "application/vnd.apple.mpegurl", for: request, on: connection)
            }
        } else if let copy, parts[2].hasSuffix(".m3u8") {
            let text = SubtitleTrackFile.playlist(file: "track-\(copy).vtt", seconds: entry.seconds)
            send(Data(text.utf8), type: "application/vnd.apple.mpegurl", for: request, on: connection)
        } else if let copy {
            let clock = lock.withLock { () -> Task<Int64, Never> in
                if let clock = tracked[parts[1]]?.clock { return clock }
                let clock = Task { await self.clock(of: entry.stream, headers: entry.headers) }
                tracked[parts[1]]?.clock = clock
                return clock
            }
            Task {
                let start = await clock.value
                let lines = lock.withLock { tracked[parts[1]]?.lines[copy] }
                let text = SubtitleTrackFile.file(lines?.cues ?? [], delay: lines?.delay ?? 0, clock: start)
                send(Data(text.utf8), type: "text/vtt", for: request, on: connection)
            }
        } else {
            reply(connection, status: 404)
        }
    }

    private func get(_ url: URL, headers: [String: String], range: String? = nil, then: @escaping @Sendable (Data?, HTTPURLResponse?) -> Void) {
        var outgoing = URLRequest(url: url)
        outgoing.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers { outgoing.setValue(value, forHTTPHeaderField: field) }
        if let range { outgoing.setValue(range, forHTTPHeaderField: "Range") }
        fetcher.dataTask(with: outgoing) { data, response, _ in then(data, response as? HTTPURLResponse) }.resume()
    }

    private func get(_ url: URL, headers: [String: String], range: String? = nil) async -> (data: Data, url: URL)? {
        await withCheckedContinuation { continuation in
            get(url, headers: headers, range: range) { data, response in
                guard let data, let response, (200..<300).contains(response.statusCode) else { return continuation.resume(returning: nil) }
                continuation.resume(returning: (data, response.url ?? url))
            }
        }
    }

    /// The stream's clock at its start: its first variant's first segment, looked into once.
    private func clock(of stream: URL, headers: [String: String]) async -> Int64 {
        guard var playlist = await get(stream, headers: headers) else { return 0 }
        if let media = DisguisedSegments.firstMediaPlaylist(String(decoding: playlist.data, as: UTF8.self), url: playlist.url) {
            guard let found = await get(media, headers: headers) else { return 0 }
            playlist = found
        }
        guard let first = StreamClock.firstSegment(String(decoding: playlist.data, as: UTF8.self), url: playlist.url) else { return 0 }
        let from = first.range?.lowerBound ?? 0
        guard let segment = await get(first.segment, headers: headers, range: "bytes=\(from)-\(from + 299_999)") else { return 0 }
        var header: Data?
        if let piece = first.header { header = await get(piece, headers: headers)?.data }
        return StreamClock.start(of: segment.data, header: header) ?? 0
    }

    private static func passedOnURL(_ url: URL, ext: String, port: UInt16, token: String) -> URL? {
        URL(string: "http://127.0.0.1:\(port)/p/\(token)/\(DisguisedSegments.encode(url)).\(ext)")
    }

    /// The address a downloaded file is served at (starting the server if it isn't running).
    func url(for path: String) async -> URL? {
        guard let port = await start() else { return nil }
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? String($0)
        }.joined(separator: "/")
        return URL(string: "http://127.0.0.1:\(port)/\(encoded)")
    }

    /// The port it listens on, once it's ready (nil if it can't start).
    func start() async -> UInt16? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let port {
                lock.unlock()
                continuation.resume(returning: port)
                return
            }
            waiting.append(continuation)
            let listens = listener == nil && !isStarting
            if listens { isStarting = true }
            lock.unlock()
            if listens { listen() }
        }
    }

    /// Goes up each time it's started again: what was opened on an earlier run has lost it.
    var run: Int { lock.withLock { generation } }

    /// Whether an address is this server's (as it is now, or as it was).
    func serves(_ url: URL) -> Bool {
        guard url.host() == "127.0.0.1", let asked = url.port else { return false }
        return lock.withLock { [port, lastPort].contains(UInt16(asked)) }
    }

    /// After the app's been away: whether it still answers (iOS closes a suspended app's
    /// sockets, without always saying so). When it doesn't, it's started again; false: whatever
    /// was playing from it has to be opened again.
    @discardableResult
    func checkUp() async -> Bool {
        let check = lock.withLock { () -> Task<Bool, Never> in
            if let checking { return checking }
            let task = Task { await self.look() }
            checking = task
            return task
        }
        let answers = await check.value
        lock.withLock { if checking == check { checking = nil } }
        return answers
    }

    private func look() async -> Bool {
        guard lock.withLock({ lastPort != nil }) else { return true } // never needed so far
        if let port = readyPort, let url = URL(string: "http://127.0.0.1:\(port)/ping") {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
            request.setValue("close", forHTTPHeaderField: "Connection")
            if let answer = try? await URLSession.shared.data(for: request), (answer.1 as? HTTPURLResponse)?.statusCode == 200 { return true }
        }
        let dead = lock.withLock { () -> NWListener? in
            defer { listener = nil; port = nil; generation += 1 }
            return listener
        }
        dead?.cancel()
        try? await Task.sleep(for: .milliseconds(50)) // its port's free again
        _ = await start()
        return false
    }

    private func listen() {
        let parameters = NWParameters.tcp
        let last = lock.withLock { lastPort }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: last.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            finishStarting(nil)
            return
        }
        let current = lock.withLock {
            self.listener = listener
            generation += 1
            return generation
        }
        listener.stateUpdateHandler = { [weak self] state in
            self?.changed(state, generation: current)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        listener.start(queue: queue)
    }

    private func changed(_ state: NWListener.State, generation current: Int) {
        switch state {
        case .ready:
            finishStarting(lock.withLock { generation == current ? listener?.port?.rawValue : nil })
        case .failed, .cancelled:
            // started again on the next request (iOS may close it while SciRoo's in the background)
            // (one that's been replaced has nothing to say about the one that's starting)
            guard lock.withLock({ generation == current }) else { return }
            let failed = lock.withLock { () -> NWListener? in
                defer { listener = nil; port = nil }
                return listener
            }
            failed?.cancel()
            // the port it had before is someone else's now: any other
            let retries = failed != nil && lock.withLock { () -> Bool in
                defer { lastPort = nil }
                return lastPort != nil && isStarting
            }
            if retries { listen() } else { finishStarting(nil) }
        default:
            break
        }
    }

    private func finishStarting(_ port: UInt16?) {
        let continuations = lock.withLock {
            if let port { (self.port, lastPort) = (port, port) }
            isStarting = false
            defer { waiting = [] }
            return waiting
        }
        for continuation in continuations { continuation.resume(returning: port) }
    }

    #if DEBUG
    /// Its socket closed under it, as iOS does to a suspended app, without a word.
    func closeForTesting() {
        lock.withLock { listener }?.newConnectionHandler = { $0.cancel() }
    }
    #endif

    // MARK: Requests

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHead(connection, buffer: Data())
    }

    /// Reads up to the blank line that ends the request's head.
    private func receiveHead(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.respond(to: head, on: connection)
            } else if error != nil || isComplete || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.receiveHead(connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: String, on connection: NWConnection) {
        guard let request = LocalHTTP.request(head) else { return reply(connection, status: 400) }
        guard request.method == "GET" || request.method == "HEAD" else { return reply(connection, status: 405) }
        guard let path = LocalHTTP.safePath(request.path) else { return reply(connection, status: 404) }
        if path == "ping" { return reply(connection, status: 200) }
        if path.hasPrefix("p/") { return passOn(request, path: path, on: connection) }
        if path.hasPrefix("c/") { return answerTracked(request, path: path, on: connection) }
        let file = DownloadPaths.folder.appending(path: path)
        // transport stream segments: as AVPlayer should have them, whenever they were saved
        // (just their packets, their audio's timestamps even: see `TransportStream.prepared`)
        if path.hasSuffix(".ts") {
            guard let data = try? Data(contentsOf: file) else { return reply(connection, status: 404) }
            return send(TransportStream.prepared(data), type: LocalHTTP.contentType(path), for: request, on: connection)
        }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.filePath))?[.size] as? Int64,
              let handle = try? Reader(file)
        else { return reply(connection, status: 404) }

        let status: Int, span: ClosedRange<Int64>
        switch LocalHTTP.range(request.range, size: size) {
        case .whole:
            status = 200
            span = 0...max(size - 1, 0)
        case .part(let range):
            status = 206
            span = range
        case .unsatisfiable:
            handle.close()
            return reply(connection, status: 416, extra: [("Content-Range", "bytes */\(size)")])
        }
        let length = size == 0 ? 0 : span.upperBound - span.lowerBound + 1
        var headers = [("Content-Type", LocalHTTP.contentType(path)), ("Content-Length", "\(length)"),
                       ("Accept-Ranges", "bytes"), ("Cache-Control", "no-store"), ("Connection", "close")]
        if status == 206 { headers.append(("Content-Range", "bytes \(span.lowerBound)-\(span.upperBound)/\(size)")) }
        let head = Data(LocalHTTP.head(status: status, headers: headers).utf8)
        guard request.method == "GET", length > 0 else {
            handle.close()
            return send(connection, head, final: true)
        }
        handle.seek(to: span.lowerBound)
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                handle.close()
                return connection.cancel()
            }
            self?.stream(handle, remaining: length, to: connection)
        })
    }

    /// A passed-on stream's playlist (pointed back here) or segment (just its packets).
    private func passOn(_ request: LocalHTTP.Request, path: String, on connection: NWConnection) {
        let pieces = path.split(separator: "/")
        guard pieces.count == 3, let port = readyPort else { return reply(connection, status: 404) }
        let token = String(pieces[1]), name = String(pieces[2])
        let ext = (name as NSString).pathExtension.lowercased()
        guard let headers = lock.withLock({ tokenHeaders[token] }),
              let remote = DisguisedSegments.decode((name as NSString).deletingPathExtension)
        else { return reply(connection, status: 404) }
        var outgoing = URLRequest(url: remote)
        outgoing.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers { outgoing.setValue(value, forHTTPHeaderField: field) }
        if let range = request.range { outgoing.setValue(range, forHTTPHeaderField: "Range") }
        fetcher.dataTask(with: outgoing) { [weak self] data, response, _ in
            guard let self else { return connection.cancel() }
            guard let http = response as? HTTPURLResponse, let data else { return self.reply(connection, status: 502) }
            guard (200..<300).contains(http.statusCode) else { return self.reply(connection, status: http.statusCode) }
            var body = data, status = http.statusCode
            var fields: [(String, String)]
            if ext == "m3u8" || data.prefix(7) == Data("#EXTM3U".utf8) {
                // its addresses made absolute; playlists and disguised segments pointed back here
                let text = DisguisedSegments.rewrite(String(decoding: data, as: UTF8.self), url: http.url ?? remote) { url, kind in
                    switch kind {
                    case .playlist:
                        return Self.passedOnURL(url, ext: "m3u8", port: port, token: token) ?? url
                    case .segment(fragmented: false):
                        // transport stream segments come this way to be prepared (named as such
                        // when their names are a disguise); packed audio keeps its own name
                        let ext = url.pathExtension.lowercased()
                        let name = DisguisedSegments.isDisguised(url) || ext.isEmpty ? "ts" : ext
                        return Self.passedOnURL(url, ext: name, port: port, token: token) ?? url
                    default:
                        return url
                    }
                }
                body = Data(text.utf8)
                status = 200
                fields = [("Content-Type", "application/vnd.apple.mpegurl")]
            } else {
                if ext == "ts", request.range == nil {
                    body = TransportStream.prepared(data)
                    status = 200
                }
                fields = [("Content-Type", LocalHTTP.contentType("segment.\(ext)"))]
                if status == 206, let range = http.value(forHTTPHeaderField: "Content-Range") { fields.append(("Content-Range", range)) }
            }
            fields += [("Content-Length", "\(body.count)"), ("Cache-Control", "no-store"), ("Connection", "close")]
            let head = Data(LocalHTTP.head(status: status, headers: fields).utf8)
            self.send(connection, request.method == "HEAD" ? head : head + body, final: true)
        }.resume()
    }

    /// Bytes from memory, whole or the range asked for.
    private func send(_ body: Data, type: String, for request: LocalHTTP.Request, on connection: NWConnection) {
        let size = Int64(body.count)
        let status: Int, span: ClosedRange<Int64>
        switch LocalHTTP.range(request.range, size: size) {
        case .whole:
            status = 200
            span = 0...max(size - 1, 0)
        case .part(let range):
            status = 206
            span = range
        case .unsatisfiable:
            return reply(connection, status: 416, extra: [("Content-Range", "bytes */\(size)")])
        }
        let part = size == 0 ? Data() : body.subdata(in: Int(span.lowerBound)..<Int(span.upperBound) + 1)
        var fields = [("Content-Type", type), ("Content-Length", "\(part.count)"), ("Accept-Ranges", "bytes"),
                      ("Cache-Control", "no-store"), ("Connection", "close")]
        if status == 206 { fields.append(("Content-Range", "bytes \(span.lowerBound)-\(span.upperBound)/\(size)")) }
        let head = Data(LocalHTTP.head(status: status, headers: fields).utf8)
        send(connection, request.method == "HEAD" ? head : head + part, final: true)
    }

    /// The file's bytes, half a megabyte at a time.
    private func stream(_ handle: Reader, remaining: Int64, to connection: NWConnection) {
        let chunk = handle.read(Int(min(remaining, 512 * 1024)))
        let left = remaining - Int64(chunk.count)
        guard !chunk.isEmpty else {
            handle.close()
            return connection.cancel()
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil || left <= 0 {
                handle.close()
                if error != nil { connection.cancel() } else { self?.finish(connection) }
            } else {
                self?.stream(handle, remaining: left, to: connection)
            }
        })
    }

    private func reply(_ connection: NWConnection, status: Int, extra: [(String, String)] = []) {
        let head = LocalHTTP.head(status: status, headers: [("Content-Length", "0"), ("Connection", "close")] + extra)
        send(connection, Data(head.utf8), final: true)
    }

    private func send(_ connection: NWConnection, _ data: Data, final: Bool) {
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            if final { self?.finish(connection) }
        })
    }

    /// Closes after the last bytes are out.
    private func finish(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

/// A file being sent, handed between the connection's callbacks (one at a time).
private nonisolated final class Reader: @unchecked Sendable {
    private let handle: FileHandle

    init(_ url: URL) throws { handle = try FileHandle(forReadingFrom: url) }

    func seek(to offset: Int64) { try? handle.seek(toOffset: UInt64(max(offset, 0))) }
    func read(_ count: Int) -> Data { (try? handle.read(upToCount: count)) ?? Data() }
    func close() { try? handle.close() }
}
