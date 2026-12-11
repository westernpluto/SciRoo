import AVFoundation

/// Whether a stream plays straight from its host or through the phone's loopback server:
/// some hosts serve segments disguised as pictures (a fake image in front of each), which
/// AVPlayer stumbles over at every segment, popping the sound. Those go through
/// `LocalStreamServer`, which hands AVPlayer just their packets; the rest play as they are
/// (AirPlay included, which the loopback can't reach). Each stream's playlists are looked at
/// once, in a few seconds at most.
@MainActor
enum StreamRoute {
    private static var disguised: [URL: Bool] = [:]
    private static var looking: [URL: Task<Bool, Never>] = [:]

    /// Looks (once per stream) at whether its segments come disguised.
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

    /// Where the player opens it.
    static func address(for info: StreamInfo) -> URL {
        guard disguised[info.master] == true, !airPlaying,
              let passedOn = LocalStreamServer.shared.passedOn(info.master, headers: info.httpHeaders)
        else { return info.master }
        return passedOn
    }

    private static var airPlaying: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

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

    /// The master's first variant's segments (or a media playlist's own).
    @concurrent
    private static func look(_ info: StreamInfo) async -> Bool {
        guard let master = await text(info.master, headers: info.httpHeaders) else { return false }
        guard let media = DisguisedSegments.firstMediaPlaylist(master.text, url: master.url) else {
            return DisguisedSegments.areDisguised(master.text, url: master.url)
        }
        guard let playlist = await text(media, headers: info.httpHeaders) else { return false }
        return DisguisedSegments.areDisguised(playlist.text, url: playlist.url)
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
