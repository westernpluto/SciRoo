import AVFoundation

/// Streams whose playlists were loaded ahead of time (the show page's Play/Resume episode, the
/// next episode near the end of this one), so the player starts without that round trip and
/// with its connection to the video host already open.
@MainActor
enum PreparedAssets {
    private static var assets: [URL: (asset: AVURLAsset, date: Date)] = [:]
    /// Stream links can be signed and expire; don't hand out an old one.
    private static let lifetime: TimeInterval = 240

    /// The prepared asset for this stream if there is one (taken, so it's used once), else a new one.
    static func asset(for info: StreamInfo) -> AVURLAsset {
        if let kept = assets.removeValue(forKey: info.master), Date.now.timeIntervalSince(kept.date) < lifetime {
            return kept.asset
        }
        return make(info)
    }

    /// Loads the stream's playlist now, for the player to pick up later.
    static func prepare(_ info: StreamInfo) async {
        guard !info.isOffline else { return }
        if let kept = assets[info.master], Date.now.timeIntervalSince(kept.date) < lifetime { return }
        // straight from its host, or through the loopback (disguised segments): decided first
        await StreamRoute.decide(info)
        let asset = make(info)
        assets[info.master] = (asset, .now)
        // keep a few: the show page's episode and the next one
        if assets.count > 3, let oldest = assets.min(by: { $0.value.date < $1.value.date })?.key {
            assets[oldest] = nil
        }
        _ = try? await asset.load(.isPlayable)
    }

    static func make(_ info: StreamInfo) -> AVURLAsset {
        // The stream host checks the referer, and some Miruro servers the origin too
        // (ani-cli passes them with `--referrer` / `-H`). AVPlayer sends them for every
        // playlist and segment request of the asset.
        AVURLAsset(url: StreamRoute.address(for: info), options: [
            "AVURLAssetHTTPHeaderFieldsKey": info.httpHeaders,
            AVURLAssetHTTPUserAgentKey: SafariHTTPClient.userAgent,
        ])
    }
}
