import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif
import Testing
@testable import SciRoo

/// Live tests talk to the real sites and play real streams. They only run when `SCIROO_LIVE=1`
/// (CI's end-to-end job passes `TEST_RUNNER_SCIROO_LIVE=1`); every step's outcome and timing go
/// into `report.md` / `report.json` in `SCIROO_REPORT_DIR`, which the job publishes.
nonisolated enum Live {
    static var environment: [String: String] { ProcessInfo.processInfo.environment }
    static var isEnabled: Bool { environment["SCIROO_LIVE"] == "1" }

    /// Running behind an HTTPS proxy that only passes the usual ports (this repo's local Linux
    /// runs; a phone or CI's simulator connect directly).
    static var behindRestrictedProxy: Bool {
        #if os(Linux)
        return environment["HTTPS_PROXY"] != nil || environment["https_proxy"] != nil
        #else
        return false
        #endif
    }

    static var reportDirectory: URL? {
        guard let path = environment["SCIROO_REPORT_DIR"], !path.isEmpty else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    /// A show every source carries, with a dub and a known MAL id.
    static let query = "Frieren"
    static let malID = 52991
    static let exactKeys: Set<String> = ["frieren beyond journeys end", "sousou no frieren", "frieren"]

    /// The first season among a source's results: an exact title first, else the first that
    /// mentions Frieren and isn't a later season or a short.
    static func pick(from results: [Anime]) -> Anime? {
        results.first { !$0.matchKeys.isDisjoint(with: exactKeys) }
            ?? results.first { anime in
                let key = Anime.matchKey(anime.title)
                return key.contains("frieren") && !key.contains("season") && !key.contains("mahou") && !key.contains("mini")
            }
    }
}

/// Something this machine can't check (not a failure of the app): recorded as ⚠️.
nonisolated struct LiveKnownLimit: Error, CustomStringConvertible {
    let description: String
}

nonisolated struct LiveFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Collects every step's outcome and rewrites the report after each one, so a crash or a time
/// limit still leaves everything up to that point.
nonisolated final class LiveReport: @unchecked Sendable {
    static let shared = LiveReport()

    struct Row: Codable, Sendable {
        let area: String
        let step: String
        let ok: Bool
        let seconds: Double
        let detail: String
    }

    private let lock = NSLock()
    private var rows: [Row] = []
    private var notes: [String] = []

    func record(_ row: Row) {
        lock.withLock {
            rows.append(row)
            write()
        }
        print("SCIROO-LIVE \(row.ok ? "PASS" : "FAIL") [\(row.area)] \(row.step) \(String(format: "%.2f", row.seconds))s \(row.detail)")
    }

    func note(_ text: String) {
        lock.withLock {
            notes.append(text)
            write()
        }
        print("SCIROO-LIVE NOTE \(text)")
    }

    private func write() {
        guard let directory = Live.reportDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let json = try? JSONEncoder().encode(rows) {
            try? json.write(to: directory.appending(path: "report.json"), options: .atomic)
        }
        var lines = ["## Live end-to-end", ""]
        let passed = rows.filter(\.ok).count
        lines.append("\(passed) of \(rows.count) steps passed.")
        lines.append("")
        lines.append("| | Area | Step | Time | Detail |")
        lines.append("|-|-|-|-:|-|")
        for row in rows {
            let detail = row.detail.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
            lines.append("| \(row.ok ? "✅" : "❌") | \(row.area) | \(row.step) | \(String(format: "%.2f s", row.seconds)) | \(detail.prefix(220)) |")
        }
        if !notes.isEmpty {
            lines.append("")
            lines.append("### Notes")
            lines += notes.map { "- \($0)" }
        }
        try? lines.joined(separator: "\n").appending("\n")
            .write(to: directory.appending(path: "report.md"), atomically: true, encoding: .utf8)
    }
}

/// Runs one step of a live test, timing it and recording the outcome; rethrows a failure so
/// the test stops there. Written `step(area, name) { … } detail: { "\($0)" }`: the body comes
/// first, so its result type is known when the detail closure is checked.
/// `cloudflareExpected`: a Cloudflare check is something CI can't judge (its data-centre address
/// gets checks a phone doesn't), so it's recorded as a known limit (⚠️), not a failure; the
/// error is still thrown for the caller to stop on.
@discardableResult
func step<T>(_ area: String, _ name: String, cloudflareExpected: Bool = false, _ body: () async throws -> T,
             detail: (T) -> String = { _ in "" }) async throws -> T {
    let clock = ContinuousClock()
    let start = clock.now
    do {
        let value = try await body()
        LiveReport.shared.record(.init(area: area, step: name, ok: true, seconds: (clock.now - start).inSeconds,
                                       detail: detail(value)))
        return value
    } catch ProviderError.cloudflare where cloudflareExpected {
        LiveReport.shared.record(.init(area: area, step: name, ok: true, seconds: (clock.now - start).inSeconds,
                                       detail: "⚠️ Cloudflare's check from CI's address: can't be judged here"))
        throw ProviderError.cloudflare
    } catch let limit as LiveKnownLimit {
        LiveReport.shared.record(.init(area: area, step: name, ok: true, seconds: (clock.now - start).inSeconds,
                                       detail: "⚠️ \(limit.description)"))
        throw limit
    } catch {
        LiveReport.shared.record(.init(area: area, step: name, ok: false, seconds: (clock.now - start).inSeconds,
                                       detail: String(describing: error)))
        throw error
    }
}

/// Like `step`, for a check that shouldn't stop the test when it fails.
@discardableResult
func softStep<T>(_ area: String, _ name: String, cloudflareExpected: Bool = false, _ body: () async throws -> T,
                 detail: (T) -> String = { _ in "" }) async -> T? {
    try? await step(area, name, cloudflareExpected: cloudflareExpected, body, detail: detail)
}

nonisolated extension Duration {
    var inSeconds: Double {
        let (whole, fraction) = components
        return Double(whole) + Double(fraction) / 1e18
    }
}

/// Proves a stream would play, without a player: an MP4 serves its first bytes; an HLS
/// playlist loads, one of its variants loads, and that variant's first segment downloads. The
/// requests carry the same headers and user agent the player sends.
nonisolated enum Playability {
    @concurrent
    static func verify(_ info: StreamInfo) async throws -> String {
        let headers = info.httpHeaders
        if !info.master.absoluteString.lowercased().contains(".m3u8") {
            let bytes: Int, status: Int, type: String, total: Int64?
            do {
                (bytes, status, type, total) = try await firstBytes(of: info.master, headers: headers)
            } catch where Live.behindRestrictedProxy && info.source == .animegg {
                // AnimeGG's /play redirects to a video host on port 8161, which a proxy that
                // only passes HTTPS on 443 (like the one these tests run behind locally) refuses
                throw LiveKnownLimit(description: "AnimeGG's video host (port 8161) isn't reachable through this machine's proxy: \(error.localizedDescription)")
            }
            guard (200..<300).contains(status), bytes >= 1024 else {
                throw LiveFailure("file: HTTP \(status), \(bytes) bytes")
            }
            // a few megabytes is a site's placeholder clip, not an episode (AnimeHeaven's, 2026-12-13)
            let size = total.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            if let total, total < 4_000_000 {
                throw LiveFailure("file of \(size ?? "?"): a placeholder, not the episode (\(info.master.absoluteString))")
            }
            return "file (\(type)), HTTP \(status), \(size.map { "\($0) in all" } ?? "\(bytes) bytes") from \(info.master.host() ?? "?")"
        }

        let (master, masterStatus, masterURL) = try await SafariHTTPClient.shared.fetch(info.master, headers: headers)
        guard (200..<300).contains(masterStatus), master.hasPrefix("#EXTM3U") else {
            throw LiveFailure("playlist: HTTP \(masterStatus), starts \(master.prefix(40).debugDescription)")
        }
        var media = master
        var mediaURL = masterURL
        let variants = HLSMasterPlaylist.parse(master, baseURL: masterURL).variants
        if let lowest = variants.last {
            let (body, status, url) = try await SafariHTTPClient.shared.fetch(lowest.url, headers: headers)
            guard (200..<300).contains(status), body.contains("#EXTINF") else {
                throw LiveFailure("variant \(lowest.label): HTTP \(status)")
            }
            media = body
            mediaURL = url
        }
        guard let segmentLine = media.split(whereSeparator: \.isNewline).first(where: { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              let segment = URL(string: String(segmentLine).trimmingCharacters(in: .whitespaces), relativeTo: mediaURL)?.absoluteURL
        else { throw LiveFailure("no segments in the media playlist") }
        let (bytes, status, _, _) = try await firstBytes(of: segment, headers: headers)
        guard (200..<300).contains(status), bytes >= 512 else {
            throw LiveFailure("segment: HTTP \(status), \(bytes) bytes")
        }
        let encrypted = media.contains("#EXT-X-KEY") ? ", encrypted" : ""
        return "HLS, \(variants.count) variants (\(variants.map(\.label).joined(separator: " "))), segment HTTP \(status)\(encrypted), \(info.subtitles.count) subtitle tracks, host \(info.master.host() ?? "?")"
    }

    /// The first 64 KB of `url` (a Range request, as AVPlayer makes).
    @concurrent
    static func firstBytes(of url: URL, headers: [String: String]) async throws -> (bytes: Int, status: Int, type: String, total: Int64?) {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await SafariHTTPClient.shared.session.data(for: request)
        let http = response as? HTTPURLResponse
        // the whole file's size, from "bytes 0-65535/202051404"
        let total = http?.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) }
        return (data.count, http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Content-Type") ?? "?", total)
    }
}

/// Each source on its own, with no fallback to the others (so a broken source shows as broken).
nonisolated enum Direct {
    @concurrent
    static func episodes(of show: Anime) async throws -> [Episode] {
        switch show.source {
        case .hianime: try await HiAnime.shared.episodes(for: show)
        case .miruro: try await Miruro.shared.episodes(for: show)
        case .animeheaven: try await AnimeHeaven.shared.episodes(for: show)
        case .animegg: try await AnimeGG.shared.episodes(for: show)
        }
    }

    @concurrent
    static func stream(_ episode: Episode, of show: Anime, mode: AudioMode) async throws -> StreamInfo {
        switch show.source {
        case .hianime: try await HiAnime.shared.stream(for: episode, mode: mode)
        case .miruro: try await Miruro.shared.stream(for: episode, of: show, mode: mode)
        case .animeheaven: try await AnimeHeaven.shared.stream(for: episode, mode: mode)
        case .animegg: try await AnimeGG.shared.stream(for: episode, mode: mode)
        }
    }
}

/// Waits on the main actor until `condition` holds, polling; false on timeout.
@discardableResult
func waitUntil(timeout: Duration, poll: Duration = .milliseconds(100), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: poll)
    }
    return true
}
