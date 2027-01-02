import AVFoundation
import AVKit

/// Whether a stream plays straight from its host or through the phone's loopback server.
/// Some streams pop as AVPlayer plays them: their audio's timestamps wander off its frames
/// (made from files that kept whole milliseconds), or their segments come disguised as
/// pictures. Those go through `LocalStreamServer`, which hands AVPlayer each segment prepared
/// (`TransportStream.prepared`); the rest play as they are (AirPlay included, which the
/// loopback can't reach). Each stream is looked at once, in a few seconds at most: its
/// playlists, and the start of one audio segment.
@MainActor
enum StreamRoute {
    /// Streams looked at: whether they need preparing.
    private static var disguised: [URL: Bool] = [:]
    private static var looking: [URL: Task<Bool, Never>] = [:]

    /// Looks (once per stream) at whether it needs preparing.
    @discardableResult
    static func decide(_ info: StreamInfo) async -> Bool {
        guard !info.isOffline, DownloadPlan.isHLS(info) else { return false }
        if let known = disguised[info.master] { return known }
        let look = looking[info.master] ?? Task { await Self.lookWithin(info, seconds: 3) }
        looking[info.master] = look
        let answer = await look.value
        disguised[info.master] = answer
        looking[info.master] = nil
        return answer
    }

    /// Where the player opens it: with SciRoo's subtitles on it as a track, for picture in picture
    /// (see `SubtitleTrackFile`), when it has any that SciRoo draws.
    static func address(for info: StreamInfo) -> URL {
        let plain = plainAddress(for: info)
        guard !info.subtitles.isEmpty, DownloadPlan.isHLS(info), !airPlaying, AVPictureInPictureController.isPictureInPictureSupported() || addsTrackAnyway
        else { return plain }
        return LocalStreamServer.shared.tracked(plain, headers: info.httpHeaders) ?? plain
    }

    /// For the tests: a simulator has no picture in picture.
    static var addsTrackAnyway = false

    private static func plainAddress(for info: StreamInfo) -> URL {
        guard disguised[info.master] == true, !airPlaying,
              let passedOn = LocalStreamServer.shared.passedOn(info.master, headers: info.httpHeaders)
        else { return info.master }
        return passedOn
    }

    #if os(macOS)
    /// (the player itself knows, on a Mac: see `PlayerModel.attachPlayer`)
    static var airPlaying = false
    #else
    static var airPlaying: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }
    #endif

    /// Not sure in time: it plays as it is.
    @concurrent
    private static func lookWithin(_ info: StreamInfo, seconds: Double) async -> Bool {
        await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await look(info) }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? false
        }
    }

    /// The master's first variant (or a media playlist itself): its segments' names, then the
    /// start of a segment with its audio (the audio rendition's, when the audio has its own).
    @concurrent
    private static func look(_ info: StreamInfo) async -> Bool {
        let headers = info.httpHeaders
        guard let master = await text(info.master, headers: headers) else { return false }
        var playlist = master
        if let media = DisguisedSegments.firstMediaPlaylist(master.text, url: master.url) {
            guard let found = await text(media, headers: headers) else { return false }
            playlist = found
        }
        if DisguisedSegments.areDisguised(playlist.text, url: playlist.url) { return true }
        if let audio = DisguisedSegments.audioPlaylist(master.text, url: master.url),
           let found = await text(audio, headers: headers) {
            if DisguisedSegments.areDisguised(found.text, url: found.url) { return true }
            playlist = found
        }
        guard let segment = DisguisedSegments.sampleSegment(playlist.text, url: playlist.url),
              segment.pathExtension.lowercased() != "m4s", segment.pathExtension.lowercased() != "mp4",
              let start = await data(segment, headers: headers, range: "bytes=0-399999")
        else { return false }
        return TransportStream.hasUnevenAudio(start)
    }

    @concurrent
    private static func data(_ url: URL, headers: [String: String], range: String) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(range, forHTTPHeaderField: "Range")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        guard let fetched = try? await URLSession.shared.data(for: request),
              let http = fetched.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return fetched.0
    }

    @concurrent
    private static func text(_ url: URL, headers: [String: String]) async -> (text: String, url: URL)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        guard let fetched = try? await URLSession.shared.data(for: request),
              let http = fetched.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return (String(decoding: fetched.0, as: UTF8.self), http.url ?? url)
    }
}
