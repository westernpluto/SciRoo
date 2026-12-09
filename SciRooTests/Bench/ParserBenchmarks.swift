import Foundation
import Testing
@testable import SciRoo

/// Each parser against full-size pages saved from the sites, timed over many runs. Runs only
/// with `SCIROO_PAGES=<folder of saved pages>`; meant for an optimized build, which is what ships:
///
///     SCIROO_PAGES=… swift test -c release -Xswiftc -enable-testing --filter ParserBenchmarks
// nonisolated: seconds of parsing mustn't hold the main actor that other tests wait on
@Suite("Parser benchmarks", .serialized, .enabled(if: Bench.folder != nil))
nonisolated struct ParserBenchmarks {
    @Test func everyParser() throws {
        func page(_ name: String) -> String? {
            Bench.folder.flatMap { try? String(contentsOf: $0.appending(path: name), encoding: .utf8) }
        }
        if let html = page("hianime-home.html") {
            Bench.time("hianime home", bytes: html.utf8.count) { HiAnime.parseHome(html).sections.count }
        }
        if let html = page("hianime-popular.html") {
            Bench.time("hianime listing", bytes: html.utf8.count) { HiAnime.parseCategoryPage(html, page: 1).items.count }
        }
        if let html = page("hianime-search.html") {
            Bench.time("hianime search", bytes: html.utf8.count) { HiAnime.parseSearchResults(html).count }
        }
        if let json = page("hianime-episodes-onepiece.json") {
            Bench.time("hianime episodes (One Piece)", bytes: json.utf8.count, runs: 20) {
                HiAnime.parseEpisodes(json, slug: "one-piece-1").count
            }
        }
        if let json = page("hianime-episodes-frieren.json") {
            Bench.time("hianime episodes (Frieren)", bytes: json.utf8.count) {
                HiAnime.parseEpisodes(json, slug: "frieren-beyond-journeys-end-481").count
            }
        }
        if let json = page("hianime-servers.json") {
            Bench.time("hianime servers", bytes: json.utf8.count) { HiAnime.embedURLs(fromServers: json, mode: .sub).count }
        }
        if let html = page("zoko-embed.html") {
            Bench.time("embed page", bytes: html.utf8.count) { HiAnime.parseEmbedPage(html) == nil ? 0 : 1 }
        }
        if let html = page("heaven-search.html") {
            Bench.time("AnimeHeaven search", bytes: html.utf8.count) { AnimeHeaven.parseSearchResults(html).count }
        }
        if let html = page("heaven-show.html") {
            Bench.time("AnimeHeaven episodes", bytes: html.utf8.count) { AnimeHeaven.parseEpisodes(html).count }
        }
        if let html = page("gg-search.html") {
            Bench.time("AnimeGG search", bytes: html.utf8.count) { AnimeGG.parseSearchResults(html).count }
        }
        if let vtt = page("subs.vtt") {
            Bench.time("WebVTT", bytes: vtt.utf8.count) { WebVTT.parse(vtt).count }
        }
        if let m3u8 = page("master.m3u8") {
            Bench.time("HLS master playlist", bytes: m3u8.utf8.count) {
                HLSMasterPlaylist.parse(m3u8, baseURL: URL(string: "https://example.com/a/master.m3u8")!).variants.count
            }
        }
        if let a = page("hianime-search.html"), let b = page("heaven-search.html"), let c = page("gg-search.html") {
            let lists = [HiAnime.parseSearchResults(a), AnimeHeaven.parseSearchResults(b), AnimeGG.parseSearchResults(c)]
            Bench.time("merge \(lists.map(\.count).reduce(0, +)) results", bytes: 0) { Catalog.merge(lists).count }
        }
        let decoded = String(repeating: "Frieren &amp; Fern&#39;s &quot;journey&quot; &#x2014; ", count: 2_000)
        Bench.time("htmlDecoded", bytes: decoded.utf8.count) { decoded.htmlDecoded.count }
    }
}

nonisolated enum Bench {
    static var folder: URL? {
        guard let path = ProcessInfo.processInfo.environment["SCIROO_PAGES"], !path.isEmpty else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    /// Median and best of `runs` (after one warm-up), printed as `SCIROO-BENCH` lines.
    static func time(_ name: String, bytes: Int, runs: Int = 50, _ body: () -> Int) {
        let clock = ContinuousClock()
        var count = body()
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = clock.now
            count = body()
            let elapsed = clock.now - start
            samples.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
        }
        samples.sort()
        let size = bytes > 0 ? String(format: ", %.0f KB", Double(bytes) / 1024) : ""
        print(String(format: "SCIROO-BENCH %-30@ median %8.3f ms  best %8.3f ms  (%d items%@)",
                     name as NSString, samples[samples.count / 2], samples[0], count, size as NSString))
    }
}
