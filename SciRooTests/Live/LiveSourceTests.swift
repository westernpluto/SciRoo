import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import SciRoo

/// Every source on its own, the way the app uses it: search, the episode list, sub and dub
/// streams, that the stream really downloads, and its subtitles.
@Suite("Live: each source", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(5)))
struct LiveSourceTests {
    @Test("search → episodes → stream → playable", arguments: Source.allCases)
    func source(_ source: Source) async throws {
        let area = source.name
        let results: [Anime]
        do {
            results = try await step(area, "search “\(Live.query)”", cloudflareExpected: true) {
                try await Catalog.search(Live.query, in: source)
            } detail: { "\($0.count) results: \($0.prefix(4).map(\.title).joined(separator: "; "))" }
        } catch ProviderError.cloudflare {
            return // recorded as a known limit
        }
        let show = try await step(area, "find the show") {
            guard let show = Live.pick(from: results) else { throw LiveFailure("not among the results") }
            return show
        } detail: { "\($0.title) [\($0.id)] mal \($0.malID.map(String.init) ?? "–")" }
        let episodes = try await step(area, "episode list") {
            let list = try await Direct.episodes(of: show)
            guard list.count >= 20 else { throw LiveFailure("only \(list.count) episodes") }
            if list.count < 28 { LiveReport.shared.note("\(source.name) lists \(list.count) of Frieren's 28 episodes") }
            return list
        } detail: { "\($0.count) episodes, first \($0.first?.number ?? "–") last \($0.last?.number ?? "–")" }
        let first = try #require(episodes.first)

        let sub = try await step(area, "stream ep \(first.number) sub") {
            try await Direct.stream(first, of: show, mode: .sub)
        } detail: { describe($0) }
        do {
            try await step(area, "sub plays") { try await Playability.verify(sub) } detail: { $0 }
        } catch is LiveKnownLimit {
            return // recorded as a known limit
        }
        for (index, fallback) in sub.fallbacks.prefix(2).enumerated() {
            await softStep(area, "fallback server \(index + 1) plays") { try await Playability.verify(fallback) } detail: { $0 }
        }
        if let track = sub.subtitles.first(where: \.isDefault) ?? sub.subtitles.first {
            try await step(area, "subtitles (\(track.label))") {
                let cues = try await WebVTT.load(track.url, referer: sub.referer)
                guard cues.count >= 20 else { throw LiveFailure("only \(cues.count) cues") }
                return cues
            } detail: { "\($0.count) cues, first at \(TimeFormat.string($0.first?.start ?? 0))" }
        }

        if source.hasDub {
            let dub = try await step(area, "stream ep \(first.number) dub") {
                try await Direct.stream(first, of: show, mode: .dub)
            } detail: { describe($0) }
            try await step(area, "dub plays") { try await Playability.verify(dub) } detail: { $0 }
        }

        // a later episode too: the first is often special-cased
        if episodes.count > 12 {
            let later = episodes[11]
            do {
                let info = try await step(area, "stream ep \(later.number) sub") {
                    do {
                        return try await Direct.stream(later, of: show, mode: .sub)
                    } catch ProviderError.noSources(.sub) {
                        // the source's own copies are gone (its files answer 404): the site's
                        // content, not the app's
                        throw LiveKnownLimit(description: "\(source.name)'s copies of episode \(later.number) are gone (its files answer 4xx)")
                    }
                } detail: { describe($0) }
                try await step(area, "ep \(later.number) plays") { try await Playability.verify(info) } detail: { $0 }
            } catch is LiveKnownLimit {
                // what matters is that the episode still plays, from another source
                let info = try await step(area, "ep \(later.number) plays from another source") {
                    try await Catalog.stream(for: later, of: show, mode: .sub, fresh: true)
                } detail: { describe($0) }
                try await step(area, "ep \(later.number) from \(info.source.name) plays") { try await Playability.verify(info) } detail: { $0 }
            }
        }
    }

    /// The player hianime embeds, keyed by MAL id: what any show with a MAL id falls back to.
    @Test("MAL-keyed player")
    func malPlayer() async throws {
        for mode in AudioMode.allCases {
            let info = try await step("MAL player", "stream mal \(Live.malID) ep 1 \(mode.label)") {
                try await HiAnime.shared.stream(malID: Live.malID, episode: 1, mode: mode)
            } detail: { describe($0) }
            try await step("MAL player", "\(mode.label) plays") { try await Playability.verify(info) } detail: { $0 }
        }
    }

    /// What to watch comes from AniList, not a site: the home page's lists in one request,
    /// Browse's lists a page at a time, and a listed show found on the sources when it's opened.
    @Test("AniList's lists: home and Browse")
    func browse() async throws {
        let area = "Browse"
        let home = try await step(area, "home lists (one AniList request)") {
            try await Discover.home()
        } detail: { home in
            "\(home.spotlight.count) spotlight; " + home.sections.map { "\($0.title) \($0.items.count)" }.joined(separator: ", ")
        }
        #expect(home.spotlight.count >= 3)
        #expect(home.sections.count >= 3)
        #expect(home.spotlight.allSatisfy { $0.banner != nil })
        #expect(home.sections.contains { $0.isRanked && $0.items.count == 10 })

        let first = try await step(area, "All-Time Popular page 1") {
            try await Discover.page(.popular, page: 1, fresh: true)
        } detail: { "\($0.items.count) shows; first \($0.items.first?.anime.title ?? "none")" }
        #expect(first.items.count == Discover.pageSize)
        #expect(first.hasMore)
        let second = try await step(area, "All-Time Popular page 2") {
            try await Discover.page(.popular, page: 2, fresh: true)
        } detail: { "\($0.items.count) shows" }
        let firstIDs = first.items.map(\.id), secondIDs = second.items.map(\.id)
        #expect(Set(firstIDs).isDisjoint(with: secondIDs))
        let cached = try await step(area, "All-Time Popular page 1 again (kept)") {
            try await Discover.page(.popular, page: 1)
        } detail: { "\($0.items.count) shows" }
        let cachedIDs = cached.items.map(\.id)
        #expect(cachedIDs == firstIDs)
        for category in [BrowseCategory.genre("Action"), .tag("Isekai"), .movies] {
            let page = try await step(area, category.title) {
                try await Discover.page(category, page: 1, fresh: true)
            } detail: { "\($0.items.count) shows" }
            #expect(page.items.count >= 20)
        }
        let tv = try await step(area, "This Season, TV only") {
            try await Discover.page(.thisSeason, kind: .tv, page: 1, fresh: true)
        } detail: { "\($0.items.count) shows" }
        #expect(tv.items.allSatisfy { ["TV", "TV Short", "ONA"].contains($0.type ?? "") })

        // a listed show opens: it's found on the sources
        if let popular = first.items.first, let entry = ShowInfo.Entry(listed: popular.anime) {
            try await step(area, "\(popular.anime.title), found on the sources") {
                guard let show = await Catalog.findShow(entry) else { throw LiveFailure("on no source") }
                return show
            } detail: { "\($0.title) on \($0.source.name)" }
        }

        #if canImport(UIKit)
        // artwork through the image pipeline (the app's, so iOS only)
        let posters = (home.sections.first?.items ?? []).compactMap(\.anime.poster).prefix(6)
        try await step(area, "\(posters.count) posters (downsampled)") {
            var decoded = 0
            for url in posters {
                if await ImagePipeline.shared.image(url, pixels: 480) != nil { decoded += 1 }
            }
            guard decoded == posters.count else { throw LiveFailure("\(decoded) of \(posters.count)") }
            return decoded
        } detail: { "\($0) decoded" }
        if let banner = home.spotlight.first?.banner {
            try await step(area, "spotlight banner") {
                guard let image = await ImagePipeline.shared.image(banner, pixels: 1280) else { throw LiveFailure("no image") }
                return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            } detail: { "\(Int($0.width))×\(Int($0.height)) px" }
        }
        #endif
    }

    #if canImport(UIKit)
    /// The test host is the app itself, launched without XCUITest's automation: how long its
    /// own start-up took to show the home feed (fetched, on CI's fresh simulator).
    @Test("app start-up in the test host")
    func hostStartUp() async throws {
        let ready = await waitUntil(timeout: .seconds(60)) { LaunchClock.homeReadyFromApp != nil }
        let screen = LaunchClock.firstScreenFromApp.map { String(format: "%.2f s", $0) } ?? "–"
        let feed = LaunchClock.homeReadyFromApp ?? -1
        LiveReport.shared.record(.init(area: "Start-up", step: "app code → first screen → home feed (test host)", ok: ready,
                                       seconds: max(feed, 0),
                                       detail: "first screen at \(screen), feed \(LaunchClock.feedWasSaved ? "saved" : "fetched") at \(String(format: "%.2f s", feed))"))
        #expect(ready)
    }
    #endif

    @Test("AniSkip and the MAL id lookup")
    func skipTimes() async throws {
        let area = "Metadata"
        // Jujutsu Kaisen episode 3 has both an opening and an ending in AniSkip
        try await step(area, "AniSkip JJK ep 3") {
            let intervals = await AniSkip.intervals(malID: 40748, episode: 3)
            guard !intervals.isEmpty else { throw LiveFailure("no intervals") }
            return intervals
        } detail: { $0.map { "\($0.kind.rawValue) \(TimeFormat.string($0.start))–\(TimeFormat.string($0.end))" }.joined(separator: ", ") }
        try await step(area, "AniSkip Frieren ep 5") {
            await AniSkip.intervals(malID: Live.malID, episode: 5)
        } detail: { "\($0.count) intervals" }
        try await step(area, "MAL id by title (AniList)") {
            let id = await MALLookup.malID(for: Anime(id: "animeheaven:test", title: "Frieren: Beyond Journey's End", source: .animeheaven))
            guard id == Live.malID else { throw LiveFailure("got \(id.map(String.init) ?? "nil")") }
            return id
        } detail: { "\($0.map(String.init) ?? "none")" }
    }
}

/// How the app combines the sources: one merged search, an episode list with fallback, and
/// stream resolution, cold and kept.
@Suite("Live: combined", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(5)))
struct LiveCombinedTests {
    @Test func searchMergesSources() async throws {
        let area = "Combined"
        let lists = try await step(area, "search every source at once") {
            try await withThrowingTaskGroup(of: (Int, [Anime]).self, returning: [[Anime]].self) { group in
                for (index, source) in Source.allCases.enumerated() {
                    group.addTask { (index, (try? await Catalog.search(Live.query, in: source)) ?? []) }
                }
                var lists = [[Anime]](repeating: [], count: Source.allCases.count)
                for try await (index, list) in group { lists[index] = list }
                return lists
            }
        } detail: { "\($0.map(\.count))" }
        let merged = try await step(area, "merge") { Catalog.merge(lists) } detail: { "\($0.count) shows" }
        let show = try await step(area, "Frieren on several sources") {
            guard let show = Live.pick(from: merged) else { throw LiveFailure("missing") }
            guard show.sources.count >= 2 else { throw LiveFailure("only on \(show.sources.map(\.name))") }
            return show
        } detail: { "\($0.title): \($0.sources.map(\.name).joined(separator: ", "))" }

        let cold = try await step(area, "episodes (cold)") {
            try await Catalog.episodes(for: show, fresh: true)
        } detail: { "\($0.episodes.count) from \($0.episodes.first?.source.name ?? "–")" }
        try await step(area, "episodes (kept)") {
            let warm = try await Catalog.episodes(for: show)
            guard warm.episodes == cold.episodes else { throw LiveFailure("different list") }
            return warm
        } detail: { "\($0.episodes.count)" }
        let episode = try #require(cold.episodes.first)
        let info = try await step(area, "stream (cold)") {
            try await Catalog.stream(for: episode, of: cold.anime, mode: .sub, fresh: true)
        } detail: { describe($0) }
        try await step(area, "stream (kept)") {
            let again = try await Catalog.stream(for: episode, of: cold.anime, mode: .sub)
            guard again.fromCache, again.master == info.master else { throw LiveFailure("not kept") }
            return again
        } detail: { $0.fromCache ? "from cache" : "refetched" }
        try await step(area, "plays") { try await Playability.verify(info) } detail: { $0 }

        // the player's source menu: the same episode from each other source, no fallback
        for target in Source.allCases where target != info.source {
            await softStep(area, "switch to \(target.name)", cloudflareExpected: true) {
                try await Catalog.stream(on: target, for: episode, of: cold.anime, mode: .sub)
            } detail: { "\($0.info.source.name), \($0.episodes.count) episodes, \($0.info.server ?? "")" }
        }
    }

    /// The episode list comes from the episode guide, not the source: One Piece from AnimeHeaven
    /// (1–130 and 1033–1180 there) comes out whole, with titles; Frieren from hianime too.
    @Test func listsComeFromTheGuide() async throws {
        let area = "Episode guide"
        for (source, query, minimum) in [(Source.animeheaven, "One Piece", 1180), (.hianime, "Frieren", 28)] {
            let results = try await Catalog.search(query, in: source)
            let show = try #require(results.first { Anime.matchKey($0.title) == Anime.matchKey(query) } ?? Live.pick(from: results))
            let list = try await step(area, "\(query) from \(source.name)") {
                let list = try await Catalog.episodes(for: show, preferring: source, fresh: true)
                let missing = Catalog.missingNumbers(in: list.episodes)
                guard missing.isEmpty else { throw LiveFailure("still missing \(missing.count), e.g. \(missing.sorted().prefix(5))") }
                guard list.episodes.count >= minimum else { throw LiveFailure("only \(list.episodes.count)") }
                guard list.episodes.contains(where: { $0.title != nil }) else { throw LiveFailure("no titles") }
                // each episode its own identity: the grid draws by it
                guard Set(list.episodes.map(\.listID)).count == list.episodes.count else { throw LiveFailure("repeated episode identities") }
                return list
            } detail: { list in
                let guideOnly = list.episodes.filter(\.isGuideOnly).count
                let titled = list.episodes.filter { $0.title != nil }.count
                return "\(list.episodes.count) episodes (\(guideOnly) by number only), \(titled) titled, mal \(list.anime.malID.map(String.init) ?? "–"); ep 1 “\(list.episodes.first?.title ?? "")”"
            }
            #expect(list.anime.malID != nil)
        }
        // a guide-only episode plays (One Piece 500 isn't on AnimeHeaven)
        let results = try await Catalog.search("One Piece", in: .animeheaven)
        let show = try #require(results.first { Anime.matchKey($0.title) == "one piece" })
        let list = try await Catalog.episodes(for: show, preferring: .animeheaven)
        let missing = try #require(list.episodes.first { $0.integerNumber == 500 })
        #expect(missing.isGuideOnly)
        let info = try await step(area, "One Piece 500 (not on AnimeHeaven) resolves", { () async throws -> StreamInfo in
            try await Catalog.stream(for: missing, of: list.anime, mode: .sub, fresh: true)
        }, detail: { describe($0) })
        try await step(area, "and plays", { try await Playability.verify(info) }, detail: { $0 })
    }

    /// Show info and the franchise's seasons from AniList, and opening another season.
    @Test func seasonsAndInfo() async throws {
        let area = "Show info"
        let titan = try await step(area, "Attack on Titan: info and seasons") {
            guard let info = await ShowInfoProvider.info(malID: 16498) else { throw LiveFailure("no info") }
            guard info.seasons.count >= 4 else { throw LiveFailure("only \(info.seasons.count) seasons") }
            return info
        } detail: { info in
            "★\(info.score ?? 0) \(info.formatLabel ?? "") \(info.seasonLabel ?? ""), \(info.studios.first ?? ""), \(info.genres.count) genres; seasons: "
                + info.seasons.map { "\($0.title) (\($0.year.map(String.init) ?? "?"))" }.joined(separator: " → ")
                + "; \(info.related.count) movies/specials"
        }
        let years = titan.seasons.compactMap(\.year)
        #expect(years == years.sorted())
        #expect(titan.synopsis?.isEmpty == false)

        let frieren = try await step(area, "Frieren: seasons") {
            guard let info = await ShowInfoProvider.info(malID: Live.malID), info.seasons.count >= 2 else { throw LiveFailure("no second season") }
            return info
        } detail: { info in info.seasons.map(\.title).joined(separator: " → ") }
        let second = try #require(frieren.seasons.first { $0.malID != Live.malID })
        let found = try await step(area, "open \(second.title) from the seasons row") {
            guard let show = await Catalog.findShow(second) else { throw LiveFailure("not found on any source") }
            return show
        } detail: { "\($0.title) on \($0.source.name) [\($0.id)], mal \($0.malID.map(String.init) ?? "–")" }
        #expect(found.malID == second.malID)
        try await step(area, "its episodes, with descriptions") {
            let list = try await Catalog.episodes(for: found, fresh: true)
            guard !list.episodes.isEmpty else { throw LiveFailure("no episodes") }
            return list
        } detail: { list in
            "\(list.episodes.count) episodes; ep 1 “\(list.episodes.first?.title ?? "")”: \(list.episodes.first?.overview?.prefix(80) ?? "no description")"
        }
    }

    /// A series is one search result (its seasons, movie and dub listings folded together), and
    /// a movie that isn't out has nothing to play even where a source lists an episode for it.
    @Test func seriesInSearch() async throws {
        let area = "Search"
        let query = "eminence in shadow"
        let index = try await step(area, "AniList: which results are one series") {
            guard let index = await SeriesGrouping.index(for: query), !index.shows.isEmpty else { throw LiveFailure("no answer") }
            return index
        } detail: { index in
            "\(index.shows.count) shows in \(Set(index.shows.map(\.series)).count) series"
        }
        let hits = try await step(area, "“\(query)” lists the series once") {
            var lists: [[Anime]] = []
            for source in [Source.hianime, .animeheaven] {
                if let list = try? await Catalog.search(query, in: source) { lists.append(list) }
            }
            let results = Catalog.merge(lists)
            guard results.count > 1 else { throw LiveFailure("only \(results.count) results to fold") }
            let hits = SeriesGrouping.group(results, index: index, query: query)
            let series = hits.filter { $0.face.title.localizedCaseInsensitiveContains("eminence") }
            guard series.count == 1 else {
                throw LiveFailure("\(series.count) results for the series: \(series.map(\.face.title).joined(separator: ", "))")
            }
            return hits
        } detail: { hits in
            hits.map { "\($0.face.title) (\($0.members.count) shows\($0.summary.map { ": " + $0 } ?? ""))" }.joined(separator: "; ")
        }
        #expect(hits.first?.face.title == "The Eminence in Shadow")
        try await step(area, "Lost Echoes isn't out: nothing to play") {
            guard let info = await ShowInfoProvider.info(malID: 57584) else { throw LiveFailure("no info") }
            // released by the time this runs: nothing to check
            guard info.status == "NOT_YET_RELEASED" else { return info }
            guard info.isUnreleased(today: EpisodeGuide.today) else { throw LiveFailure("listed as out") }
            return info
        } detail: { info in
            "\(info.formatLabel ?? "?"), \(info.statusLabel ?? "?"), \(info.premiereLabel)"
        }
    }

    /// A series' movies and specials live inside it: on its page, in their own rows, and folded
    /// into it in a search rather than listed on their own.
    @Test func moviesAndSpecialsInsideTheSeries() async throws {
        let area = "Franchise"
        let piece = try await step(area, "One Piece: its movies and specials") {
            guard let info = await ShowInfoProvider.info(malID: 21), info.movies.count >= 5, info.specials.count >= 5 else {
                throw LiveFailure("too few")
            }
            return info
        } detail: { "\($0.seasons.count) season(s), \($0.movies.count) movies, \($0.specials.count) specials" }
        #expect(piece.movies.contains { $0.title.localizedCaseInsensitiveContains("Red") })
        let reze = try await step(area, "a movie's page: its series' seasons") {
            guard let info = await ShowInfoProvider.info(malID: 57555), !info.seasons.isEmpty else { throw LiveFailure("no seasons") }
            return info
        } detail: { "Chainsaw Man – The Movie: Reze Arc → \($0.seasons.map(\.title).joined(separator: ", "))" }
        #expect(reze.seasons.contains { $0.malID == 44511 })
        // a season from a page's row: its franchise is the page's, so its info is one request
        let titan = try #require(await ShowInfoProvider.info(malID: 16498))
        let flow = "franchise-\(UUID().uuidString)"
        RequestLog.shared.start(flow)
        let second = await RequestLog.$flow.withValue(flow) { await ShowInfoProvider.info(malID: 25777, franchise: titan) }
        let requests = RequestLog.shared.stop()
        try await step(area, "another season, its franchise known: \(requests.count) request(s)") {
            guard let second, second.seasons.map(\.malID) == titan.seasons.map(\.malID) else { throw LiveFailure("no info") }
            guard requests.count <= 1 else { throw LiveFailure("\(requests.count) requests") }
            return second
        } detail: { "\($0.title): \($0.seasons.count) seasons, as its series' page" }
        try await step(area, "Cyberpunk: Edgerunners: its second season (AniList: OTHER)") {
            guard let first = await ShowInfoProvider.info(malID: 42310), first.seasons.contains(where: { $0.malID == 61990 }) else {
                throw LiveFailure("no Edgerunners 2 among its seasons")
            }
            return first
        } detail: { "Seasons: \($0.seasons.map(\.title).joined(separator: ", "))" }
        try await step(area, "“cyberpunk edgerunners” in search: one series") {
            async let index = SeriesGrouping.index(for: "cyberpunk edgerunners")
            let results = (try? await Catalog.search("cyberpunk edgerunners", in: .hianime)) ?? []
            let hits = SeriesGrouping.group(results, index: await index, query: "cyberpunk edgerunners")
            let series = hits.filter { $0.face.title.localizedCaseInsensitiveContains("edgerunners") }
            guard series.count == 1 else { throw LiveFailure(series.map(\.face.title).joined(separator: ", ")) }
            return series[0]
        } detail: { "\($0.face.title): \($0.summary ?? "\($0.members.count) shows")" }
        try await step(area, "One Piece Film: Red's page: the way back to One Piece") {
            guard let red = await ShowInfoProvider.info(malID: 50410), red.seasons.contains(where: { $0.malID == 21 }) else {
                throw LiveFailure("no One Piece among its series")
            }
            return red
        } detail: { "Series: \($0.seasons.map(\.title).joined(separator: ", ")); \($0.movies.count) movies, \($0.specials.count) specials" }
        try await step(area, "“one piece” in search: the films inside the series") {
            async let index = SeriesGrouping.index(for: "one piece")
            let results = (try? await Catalog.search("one piece", in: .hianime)) ?? []
            let hits = SeriesGrouping.group(results, index: await index, query: "one piece")
            guard let main = hits.first(where: { $0.face.title.localizedCaseInsensitiveCompare("One Piece") == .orderedSame }),
                  main.members.count > 5
            else { throw LiveFailure("\(results.count) results → \(hits.count) hits") }
            return (results.count, hits.count, main.summary ?? "")
        } detail: { "\($0.0) results → \($0.1) hits; One Piece holds \($0.2)" }
    }

    /// Listings show their series' TheTVDB poster: looked up by name, the same for every season.
    @Test func seriesPosters() async throws {
        let area = "Posters"
        let titles = ["The Eminence in Shadow", "The Eminence in Shadow Season 2", "Jujutsu Kaisen (TV)", "Frieren: Beyond Journey's End"]
        // a background lookup: it gives way when AniList's minute is nearly spent (the audits
        // before it spend plenty), so wait for the minute as the app's would
        await AniListPace.wait()
        let ids = try await step(area, "MAL ids by name, in one request") {
            let found = await SeriesPosters.matches(for: titles.map { SeriesPosters.Lookup(Anime(id: $0, title: $0)) })
            let ids = found.compactMapValues { $0?.malID }
            guard ids.count == titles.count else { throw LiveFailure("\(found)") }
            return ids
        } detail: { ids in titles.map { "\($0.prefix(26)): \(ids[Anime.matchKey($0)].map(String.init) ?? "–")" }.joined(separator: "; ") }
        try await step(area, "both seasons of a series: one poster") {
            guard let first = ids[Anime.matchKey(titles[0])], let second = ids[Anime.matchKey(titles[1])] else {
                throw LiveFailure("no MAL ids")
            }
            let a = await SeriesPosters.artwork(malID: first)
            let b = await SeriesPosters.artwork(malID: second)
            guard let poster = a.poster else { throw LiveFailure("no poster") }
            guard a == b, a.series != nil else { throw LiveFailure("\(a) and \(b)") }
            return poster
        } detail: { $0.lastPathComponent }
        try await step(area, "Trending: series posters for the row") {
            let feed = try await Discover.home()
            let items = Array((feed.sections.first?.items ?? []).map(\.anime).prefix(10))
            let clock = ContinuousClock(), start = clock.now
            var posters = 0
            // AniList's lists carry MAL ids: no looking them up by name
            await withTaskGroup(of: URL?.self) { group in
                for id in items.compactMap(\.malID) { group.addTask { await SeriesPosters.artwork(malID: id).poster } }
                for await poster in group where poster != nil { posters += 1 }
            }
            guard posters > 0 else { throw LiveFailure("none") }
            return (items.count, posters, clock.now - start)
        } detail: { "\($0.1) of \($0.0) with a series poster, in \($0.2.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2))))" }
    }

    /// The schedule: what's airing this week, by weekday, and any season's anime.
    @Test func schedule() async throws {
        let area = "Schedule"
        let airing = try await step(area, "airing now, by weekday") {
            let airing = try await AnimeSchedule.airing()
            guard airing.count >= 30 else { throw LiveFailure("only \(airing.count)") }
            return airing
        } detail: { airing in
            AnimeSchedule.week(airing).map { "\($0.short) \($0.listings.count)" }.joined(separator: ", ") + " (\(airing.count) shows)"
        }
        #expect(AnimeSchedule.week(airing).filter { !$0.listings.isEmpty }.count >= 5)
        try await step(area, "Spring 2019, most popular first") {
            let page = try await AnimeSchedule.season(.spring, year: 2019)
            guard page.listings.count == 50, page.hasMore,
                  page.listings.prefix(5).contains(where: { $0.title.localizedCaseInsensitiveContains("Demon Slayer") })
            else { throw LiveFailure(page.listings.prefix(5).map(\.title).joined(separator: ", ")) }
            return page
        } detail: { $0.listings.prefix(4).map(\.title).joined(separator: ", ") }
        let current = AnimeSchedule.Season.of(.now)
        try await step(area, "this season: \(current.season.label) \(current.year)") {
            let page = try await AnimeSchedule.season(current.season, year: current.year)
            guard !page.listings.isEmpty else { throw LiveFailure("nothing") }
            return page
        } detail: { $0.listings.prefix(4).map(\.title).joined(separator: ", ") }
    }

    /// How many requests each flow takes (and how long): fewer requests is the surest speed-up.
    @Test func requestBudgets() async throws {
        let area = "Requests"
        func counted<T>(_ name: String, budget: Int, _ body: () async throws -> T) async throws -> T {
            let flow = "budget-\(UUID().uuidString)"
            RequestLog.shared.start(flow)
            let clock = ContinuousClock()
            let start = clock.now
            let value: T
            do {
                value = try await RequestLog.$flow.withValue(flow) { try await body() }
            } catch {
                _ = RequestLog.shared.stop()
                throw error
            }
            let urls = RequestLog.shared.stop()
            let paths = urls.map { "\($0.host() ?? "")\($0.path().prefix(28))" }.joined(separator: " → ")
            LiveReport.shared.record(.init(area: area, step: "\(name) (budget \(budget))", ok: urls.count <= budget,
                                           seconds: (clock.now - start).inSeconds, detail: "\(urls.count) requests: \(paths)"))
            #expect(urls.count <= budget, "\(name): \(urls.count) requests")
            return value
        }
        let results = try await counted("hianime search", budget: 1) { try await HiAnime.shared.search(Live.query) }
        let show = try #require(Live.pick(from: results))
        let list = try await counted("hianime episodes", budget: 1) { try await Catalog.episodes(for: show, preferring: .hianime, fresh: true) }
        let episode = try #require(list.episodes.first)
        // opening the show found its MAL id (for the episode guide), so even a first play goes
        // straight to the player: the embed page and the playlist
        #expect(list.anime.malID != nil)
        _ = try await counted("first play after opening the show", budget: 2) {
            try await Catalog.stream(for: episode, of: list.anime, mode: .sub, fresh: true)
        }
        // without a MAL id (no guide match): the server list, the embed page, the playlist
        var unknown = list.anime
        unknown.malID = nil
        MALIDMemo.shared.forget(unknown.id)
        let first = try await counted("first play (MAL id unknown)", budget: 3) {
            try await Catalog.stream(for: episode, of: unknown, mode: .sub, fresh: true)
        }
        // later plays: the MAL id came with the first stream, so the server list is skipped
        var known = list.anime
        known.malID = first.malID ?? Live.malID
        _ = try await counted("later play (MAL id known)", budget: 2) {
            try await Catalog.stream(for: list.episodes[1], of: known, mode: .sub, fresh: true)
        }
        _ = try await counted("kept stream", budget: 0) {
            try await Catalog.stream(for: list.episodes[1], of: known, mode: .sub)
        }
        _ = try await counted("AnimeHeaven search", budget: 1) { try await AnimeHeaven.shared.search(Live.query) }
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
