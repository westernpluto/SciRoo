import AVFoundation
import Foundation
import Network
import UIKit
@testable import SciRoo

/// A small HLS stream (two and a half minutes of a plain picture, in two-second segments), made
/// once a run, and a server for it on the loopback whose answers can be broken on purpose.
nonisolated final class TestStreams: @unchecked Sendable {
    /// What a stream's server does with a request.
    enum Behaviour: Sendable {
        case ok
        /// Refuses (a signed link that expired, a server that's down).
        case refuses(Int)
        /// Takes the request and never answers.
        case hangs
        /// Plays its playlists and first segments, then never answers for a later one.
        case hangsAfter(segment: Int)
        case slow(Double)
        /// Segments come through a little at a time, each over this many seconds (a weak signal).
        case trickles(Double)
    }

    static let duration = 150.0

    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.streams")
    private let lock = NSLock()
    private var behaviours: [String: Behaviour] = [:]
    private var requests: [String] = []
    private var held: [NWConnection] = []
    private let files: [String: Data]
    let port: UInt16

    private init(listener: NWListener, port: UInt16, files: [String: Data]) {
        (self.listener, self.port, self.files) = (listener, port, files)
    }

    static func start() async throws -> TestStreams {
        let files = try await media.value
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let box = Box()
        listener.newConnectionHandler = { connection in box.server?.serve(connection) }
        let port: UInt16 = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state { continuation.resume(returning: listener.port!.rawValue); listener.stateUpdateHandler = nil }
            }
            listener.start(queue: DispatchQueue(label: "test.streams.listener"))
        }
        let server = TestStreams(listener: listener, port: port, files: files)
        box.server = server
        return server
    }

    private final class Box: @unchecked Sendable { weak var server: TestStreams? }

    deinit { listener.cancel() }

    /// The stream called `name` (each has its own behaviour), as a source would hand it over.
    func info(_ name: String, server: String? = nil, fallbacks: [StreamInfo] = []) -> StreamInfo {
        // a host name of its own: the player shares a few connections among all it plays from one
        // host, so a test's unanswered requests would hold up the others'
        let url = URL(string: "http://t\(port).localhost:\(port)/\(name)/master.m3u8")!
        // (`SCIROO_TRACKED=1`: with subtitles, and opened as on an iPhone that has picture in picture)
        let isTracked = ProcessInfo.processInfo.environment["SCIROO_TRACKED"] == "1"
        return StreamInfo(master: url, variants: [], referer: "", subtitles: isTracked ? [lines(from: name)] : [], malID: 1, source: .miruro, server: server ?? name, fallbacks: fallbacks)
    }

    func set(_ behaviour: Behaviour, for name: String) { lock.withLock { behaviours[name] = behaviour } }
    /// How many requests a stream has had.
    func asked(for name: String) -> Int { lock.withLock { requests.filter { $0.hasPrefix("/\(name)/") }.count } }

    /// The last few things asked for.
    var recent: [String] { lock.withLock { requests.suffix(8) } }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let line = String(decoding: data, as: UTF8.self).split(separator: "\r\n").first else { return connection.cancel() }
            let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == 2 else { return self.answer(connection, 404, Data(), "text/plain") }
            let behaviour = self.lock.withLock { () -> Behaviour in
                self.requests.append(path)
                return self.behaviours[parts[0]] ?? .ok
            }
            let segment = parts[1].hasPrefix("s") ? Int(parts[1].dropFirst().prefix { $0.isNumber }) : nil
            switch behaviour {
            case .refuses(let status): return self.answer(connection, status, Data(), "text/plain")
            case .hangs: return self.hold(connection)
            case .hangsAfter(let last) where (segment ?? 0) > last: return self.hold(connection)
            case .slow(let seconds):
                self.queue.asyncAfter(deadline: .now() + seconds) { self.file(parts[1], connection) }
            case .trickles(let seconds) where segment != nil: self.trickle(parts[1], connection, over: seconds)
            default: self.file(parts[1], connection)
            }
        }
    }

    private func hold(_ connection: NWConnection) { lock.withLock { held.append(connection) } }

    /// A picture from a server as slow as `name` is set to be (each number its own colour).
    func picture(_ number: Int, from name: String) -> URL { URL(string: "http://t\(port).localhost:\(port)/\(name)/pic\(number).png")! }

    private static func picture(_ number: Int) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180)).pngData { context in
            UIColor(hue: CGFloat(number % 17) / 17, saturation: 0.6, brightness: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        }
    }

    /// A line every four seconds, each on for three: "Line 1" at 2, "Line 2" at 6…
    func lines(from name: String) -> SubtitleTrack {
        SubtitleTrack(label: "English", url: URL(string: "http://t\(port).localhost:\(port)/\(name)/lines.vtt")!, isDefault: true)
    }

    private static let lines = "WEBVTT\n\n" + (0..<36).map { number in
        func time(_ seconds: Int) -> String { String(format: "00:%02d:%02d.000", seconds / 60, seconds % 60) }
        return "\(time(2 + number * 4)) --> \(time(5 + number * 4))\nLine \(number + 1)\n\n"
    }.joined()

    private func file(_ name: String, _ connection: NWConnection) {
        if name == "lines.vtt" { return answer(connection, 200, Data(Self.lines.utf8), "text/vtt") }
        if name.hasPrefix("pic"), let number = Int(name.dropFirst(3).prefix { $0.isNumber }) {
            return answer(connection, 200, Self.picture(number), "image/png")
        }
        guard let body = files[name] else { return answer(connection, 404, Data(), "text/plain") }
        answer(connection, 200, body, name.hasSuffix("m3u8") ? "application/vnd.apple.mpegurl" : "video/mp4")
    }

    private func trickle(_ name: String, _ connection: NWConnection, over seconds: Double) {
        guard let body = files[name] else { return answer(connection, 404, Data(), "text/plain") }
        connection.send(content: Data("HTTP/1.1 200 X\r\nContent-Type: video/mp4\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8),
                        completion: .contentProcessed { _ in })
        let parts = 20, size = body.count / parts + 1
        for part in 0..<parts {
            queue.asyncAfter(deadline: .now() + seconds * Double(part + 1) / Double(parts)) {
                let piece = body.dropFirst(part * size).prefix(size), last = part == parts - 1
                connection.send(content: Data(piece), contentContext: last ? .finalMessage : .defaultMessage, isComplete: last,
                                completion: .contentProcessed { _ in if last { connection.cancel() } })
            }
        }
    }

    private func answer(_ connection: NWConnection, _ status: Int, _ body: Data, _ type: String) {
        let head = "HTTP/1.1 \(status) X\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: The stream

    private static let media = Task.detached { try await make() }

    private final class Segments: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
        var files: [String: Data] = [:]
        var list = ""
        func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
            guard segmentType == .separable else { files["init.mp4"] = data; return }
            let index = files.count - 1
            files["s\(index).m4s"] = data
            list += "#EXTINF:\(String(format: "%.3f", segmentReport?.trackReports.first?.duration.seconds ?? 2)),\ns\(index).m4s\n"
        }
    }

    private static func make() async throws -> [String: Data] {
        let (width, height, rate) = (160, 90, 5)
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(value: 2, timescale: 1)
        writer.initialSegmentStartTime = .zero
        let segments = Segments()
        writer.delegate = segments
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000, AVVideoMaxKeyFrameIntervalKey: rate * 2],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        for frame in 0..<(Int(duration) * rate) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        segments.files["video.m3u8"] = Data(("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MAP:URI=\"init.mp4\"\n"
            + segments.list + "#EXT-X-ENDLIST\n").utf8)
        segments.files["master.m3u8"] = Data("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-STREAM-INF:BANDWIDTH=90000,RESOLUTION=\(width)x\(height)\nvideo.m3u8\n".utf8)
        return segments.files
    }
}
