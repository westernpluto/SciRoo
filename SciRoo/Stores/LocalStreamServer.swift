import Foundation
import Network

/// Plays downloaded streams: AVPlayer won't open an HLS playlist from a file, so the
/// downloads folder is served over HTTP on the phone's own loopback address (127.0.0.1, which
/// nothing outside the phone can reach), read-only, files only. See `LocalHTTP`.
nonisolated final class LocalStreamServer: @unchecked Sendable {
    static let shared = LocalStreamServer()

    private let queue = DispatchQueue(label: "dev.sciroo.downloads.server")
    private let lock = NSLock()
    private var listener: NWListener?
    /// Which listener is current (one that fails is replaced on the next request).
    private var generation = 0
    private var port: UInt16?
    private var waiting: [CheckedContinuation<UInt16?, Never>] = []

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
            let starting = listener != nil
            lock.unlock()
            if !starting { listen() }
        }
    }

    private func listen() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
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
            let failed = lock.withLock { () -> NWListener? in
                guard generation == current else { return nil }
                defer { listener = nil; port = nil }
                return listener
            }
            failed?.cancel()
            finishStarting(nil)
        default:
            break
        }
    }

    private func finishStarting(_ port: UInt16?) {
        let continuations = lock.withLock {
            if let port { self.port = port }
            defer { waiting = [] }
            return waiting
        }
        for continuation in continuations { continuation.resume(returning: port) }
    }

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
        let file = DownloadPaths.folder.appending(path: path)
        guard let fullSize = (try? FileManager.default.attributesOfItem(atPath: file.filePath))?[.size] as? Int64,
              let handle = try? Reader(file)
        else { return reply(connection, status: 404) }
        // segments saved before downloads were cleaned: sent from their real packets on
        // (a disguise in front of them made AVPlayer's sound pop; see `TransportStream`)
        var skip: Int64 = 0
        if path.hasSuffix(".ts") {
            skip = Int64(TransportStream.start(of: handle.read(16_384)))
        }
        let size = fullSize - skip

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
        handle.seek(to: skip + span.lowerBound)
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                handle.close()
                return connection.cancel()
            }
            self?.stream(handle, remaining: length, to: connection)
        })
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
