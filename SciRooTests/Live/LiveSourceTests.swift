import Foundation
import Testing
import UIKit
@testable import SciRoo

/// Every source on its own, the way the app uses it: search, the episode list, sub and dub
/// streams, that the stream really downloads, and its subtitles.
@Suite("Live: each source", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(5)))
struct LiveSourceTests {
    @Test("search → episodes → stream → playable", arguments: Source.allCases)
    func source(_ source: Source) async throws {
        let area = source.name
        let results = try await step(area, "search “\(Live.query)”", detail: { "\($0.count) results: \($0.prefix(4).map(\.title).joined(separator: "; "))" }) {
            try await Catalog.search(Live.query, in: source)
        }
        let show = try await step(area, "find the show", detail: { "\($0.title) [\($0.id)] mal \($0.malID.map(String.init) ?? "–")" }) {
            guard let show = Live.pick(from: results) else { throw LiveFailure("not among the results") }
            return show
        }
        let episodes = try await step(area, "episode list", detail: { "\($0.count) episodes, first \($0.first?.number ?? "–") last \($0.last?.number ?? "–")" }) {
            let list = try await Direct.episodes(of: show)
            guard list.count >= 28 else { throw LiveFailure("only \(list.count) episodes") }
            return list
        }
        let first = try #require(episodes.first)

        let sub = try await step(area, "stream ep \(first.number) sub", detail: describe) {
            try await Direct.stream(first, of: show, mode: .sub)
        }
        try await step(area, "sub plays", detail: { $0 }) { try await Playability.verify(sub) }
        for (index, fallback) in sub.fallbacks.prefix(2).enumerated() {
            await softStep(area, "fallback server \(index + 1) plays", detail: { $0 }) { try await Playability.verify(fallback) }
        }
        if let track = sub.subtitles.first(where: \.isDefault) ?? sub.subtitles.first {
            try await step(area, "subtitles (\(track.label))", detail: { "\($0.count) cues, first at \(TimeFormat.string($0.first?.start ?? 0))" }) {
                let cues = try await WebVTT.load(track.url, referer: sub.referer)
                guard cues.count >= 20 else { throw LiveFailure("only \(cues.count) cues") }
                return cues
            }
        }

        if source.hasDub {
            let dub = try await step(area, "stream ep \(first.number) dub", detail: describe) {
                try await Direct.stream(first, of: show, mode: .dub)
            }
            try await step(area, "dub plays", detail: { $0 }) { try await Playability.verify(dub) }
        }

        // a later episode too: the first is often special-cased
        if episodes.count > 12 {
            let later = episodes[11]
            let info = try await step(area, "stream ep \(later.number) sub", detail: describe) {
                try await Direct.stream(later, of: show, mode: .sub)
            }
            try await step(area, "ep \(later.number) plays", detail: { $0 }) { try await Playability.verify(info) }
        }
    }

    /// The player hianime embeds, keyed by MAL id: what any show with a MAL id falls back to.
    @Test("MAL-keyed player")
    func malPlayer() async throws {
        for mode in AudioMode.allCases {
            let info = try await step("MAL player", "stream mal \(Live.malID) ep 1 \(mode.label)", detail: describe) {
                try await HiAnime.shared.stream(malID: Live.malID, episode: 1, mode: mode)
            }
            try await step("MAL player", "\(mode.label) plays", detail: { $0 }) { try await Playability.verify(info) }
        }
    }

    @Test("hianime home and listings")
    func browse() async throws {
        let area = "Browse"
        let home = try await step(area, "home feed", detail: { "\($0.spotlight.count) spotlight, \($0.trending.count) trending, \($0.sections.count) rows, top 10 \($0.top10[.day]?.count ?? 0), \($0.genres.count) genres" }) {
            try await HiAnime.shared.home()
        }
        #expect(home.spotlight.count >= 3)
        #expect(home.sections.count >= 3)
        #expect(!(home.top10[.day] ?? []).isEmpty)
        #expect(home.genres.count >= 20)

        let first = try await step(area, "Most Popular page 1", detail: { "\($0.items.count) shows of \($0.lastPage) pages" }) {
            try await HiAnime.shared.category(.mostPopular, page: 1, fresh: true)
        }
        #expect(first.items.count >= 20)
        let second = try await step(area, "Most Popular page 2", detail: { "\($0.items.count) shows" }) {
            try await HiAnime.shared.category(.mostPopular, page: 2, fresh: true)
        }
        let firstIDs = first.items.map(\.id), secondIDs = second.items.map(\.id)
        #expect(Set(firstIDs).isDisjoint(with: secondIDs))
        let cached = try await step(area, "Most Popular page 1 again (kept)", detail: { "\($0.items.count) shows" }) {
            try await HiAnime.shared.category(.mostPopular, page: 1)
        }
        let cachedIDs = cached.items.map(\.id)
        #expect(cachedIDs == firstIDs)
        try await step(area, "genre Action", detail: { "\($0.items.count) shows" }) {
            try await HiAnime.shared.category(.genre("Action", slug: "action"), page: 1, fresh: true)
        }

        // artwork through the image pipeline
        let posters = home.trending.compactMap(\.anime.poster).prefix(6)
        try await step(area, "\(posters.count) posters (downsampled)", detail: { "\($0) decoded" }) {
            var decoded = 0
            for url in posters {
                if await ImagePipeline.shared.image(url, pixels: 480) != nil { decoded += 1 }
            }
            guard decoded == posters.count else { throw LiveFailure("\(decoded) of \(posters.count)") }
            return decoded
        }
        if let banner = home.spotlight.first?.banner {
            try await step(area, "spotlight banner", detail: { "\(Int($0.width))×\(Int($0.height)) px" }) {
                guard let image = await ImagePipeline.shared.image(banner, pixels: 1280) else { throw LiveFailure("no image") }
                return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            }
        }
    }

    @Test("AniSkip and the MAL id lookup")
    func skipTimes() async throws {
        let area = "Metadata"
        // Jujutsu Kaisen episode 3 has both an opening and an ending in AniSkip
        try await step(area, "AniSkip JJK ep 3", detail: { $0.map { "\($0.kind.rawValue) \(TimeFormat.string($0.start))–\(TimeFormat.string($0.end))" }.joined(separator: ", ") }) {
            let intervals = await AniSkip.intervals(malID: 40748, episode: 3)
            guard !intervals.isEmpty else { throw LiveFailure("no intervals") }
            return intervals
        }
        try await step(area, "AniSkip Frieren ep 5", detail: { "\($0.count) intervals" }) {
            await AniSkip.intervals(malID: Live.malID, episode: 5)
        }
        try await step(area, "MAL id by title (AniList)", detail: { "\($0.map(String.init) ?? "none")" }) {
            let id = await MALLookup.malID(for: Anime(id: "animeheaven:test", title: "Frieren: Beyond Journey's End", source: .animeheaven))
            guard id == Live.malID else { throw LiveFailure("got \(id.map(String.init) ?? "nil")") }
            return id
        }
    }
}

/// How the app combines the sources: one merged search, an episode list with fallback, and
/// stream resolution, cold and kept.
@Suite("Live: combined", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(5)))
struct LiveCombinedTests {
    @Test func searchMergesSources() async throws {
        let area = "Combined"
        let lists = try await step(area, "search every source at once", detail: { "\($0.map(\.count))" }) {
            try await withThrowingTaskGroup(of: (Int, [Anime]).self) { group in
                for (index, source) in Source.allCases.enumerated() {
                    group.addTask { (index, (try? await Catalog.search(Live.query, in: source)) ?? []) }
                }
                var lists = [[Anime]](repeating: [], count: Source.allCases.count)
                for try await (index, list) in group { lists[index] = list }
                return lists
            }
        }
        let merged = try await step(area, "merge", detail: { "\($0.count) shows" }) { Catalog.merge(lists) }
        let show = try await step(area, "Frieren on several sources", detail: { "\($0.title): \($0.sources.map(\.name).joined(separator: ", "))" }) {
            guard let show = Live.pick(from: merged) else { throw LiveFailure("missing") }
            guard show.sources.count >= 2 else { throw LiveFailure("only on \(show.sources.map(\.name))") }
            return show
        }

        let cold = try await step(area, "episodes (cold)", detail: { "\($0.episodes.count) from \($0.episodes.first?.source.name ?? "–")" }) {
            try await Catalog.episodes(for: show, fresh: true)
        }
        try await step(area, "episodes (kept)", detail: { "\($0.episodes.count)" }) {
            let warm = try await Catalog.episodes(for: show)
            guard warm.episodes == cold.episodes else { throw LiveFailure("different list") }
            return warm
        }
        let episode = try #require(cold.episodes.first)
        let info = try await step(area, "stream (cold)", detail: describe) {
            try await Catalog.stream(for: episode, of: cold.anime, mode: .sub, fresh: true)
        }
        try await step(area, "stream (kept)", detail: { $0.fromCache ? "from cache" : "refetched" }) {
            let again = try await Catalog.stream(for: episode, of: cold.anime, mode: .sub)
            guard again.fromCache, again.master == info.master else { throw LiveFailure("not kept") }
            return again
        }
        try await step(area, "plays", detail: { $0 }) { try await Playability.verify(info) }

        // the player's source menu: the same episode from each other source, no fallback
        for target in Source.allCases where target != info.source {
            await softStep(area, "switch to \(target.name)", detail: { "\($0.info.source.name), \($0.episodes.count) episodes, \($0.info.server ?? "")" }) {
                try await Catalog.stream(on: target, for: episode, of: cold.anime, mode: .sub)
            }
        }
    }

    /// The hedged fallback, live: with the first step forced to fail slowly, the next answers
    /// within the hedge delay of the start instead of after the failure.
    @Test func hedgedFallbackLive() async throws {
        let area = "Combined"
        let attempts: [@Sendable () async throws -> StreamInfo?] = [
            {
                try await Task.sleep(for: .seconds(8))
                throw LiveFailure("simulated slow source")
            },
            { try await HiAnime.shared.stream(malID: Live.malID, episode: 2, mode: .sub) },
        ]
        let clock = ContinuousClock()
        let start = clock.now
        let result = await Catalog.firstSuccess(attempts, stagger: .seconds(1))
        let elapsed = (clock.now - start).inSeconds
        LiveReport.shared.record(.init(area: area, step: "hedged fallback (slow first step)", ok: result.value != nil,
                                       seconds: elapsed, detail: "waited for the slow step to fail at 8 s, the backup started at 1 s"))
        #expect(result.value != nil)
        #expect(elapsed < 10)
    }
}

/// One line about a resolved stream.
nonisolated func describe(_ info: StreamInfo) -> String {
    var parts = [info.source.name]
    if let server = info.server { parts.append(server) }
    parts.append(info.master.host() ?? "?")
    parts.append("\(info.variants.count) variants")
    parts.append("\(info.subtitles.count) subs")
    if let mal = info.malID { parts.append("mal \(mal)") }
    if !info.fallbacks.isEmpty { parts.append("\(info.fallbacks.count) fallbacks") }
    return parts.joined(separator: ", ")
}
