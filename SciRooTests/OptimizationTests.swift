import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import SciRoo

@Suite("Timed cache")
struct TimedCacheTests {
    @Test func keepsValuesForItsLifetime() {
        let cache = TimedCache<Int>(lifetime: 60)
        let start = Date(timeIntervalSince1970: 1_000)
        cache.store(7, for: "a", now: start)
        #expect(cache.value(for: "a", now: start.addingTimeInterval(59)) == 7)
        #expect(cache.value(for: "a", now: start.addingTimeInterval(61)) == nil)
        // an expired entry is gone for good
        #expect(cache.value(for: "a", now: start) == nil)
    }

    @Test func removeAndMissingKeys() {
        let cache = TimedCache<String>()
        cache.store("x", for: "k")
        #expect(cache.value(for: "k") == "x")
        cache.remove("k")
        #expect(cache.value(for: "k") == nil)
        #expect(cache.value(for: "never") == nil)
    }

    @Test func staysWithinItsLimit() {
        let cache = TimedCache<Int>(lifetime: 600, limit: 8)
        let start = Date(timeIntervalSince1970: 1_000)
        for index in 0..<20 {
            cache.store(index, for: "k\(index)", now: start.addingTimeInterval(Double(index)))
        }
        let now = start.addingTimeInterval(30)
        let kept = (0..<20).filter { cache.value(for: "k\($0)", now: now) != nil }
        #expect(kept.count <= 8)
        // the newest always survives
        #expect(kept.contains(19))
        #expect(!kept.contains(0))
    }
}

@Suite("Parallel fallback")
nonisolated struct FirstSuccessTests {
    struct Failure: Error {}

    @Test func earlierAttemptWinsEvenWhenSlower() async {
        let attempts: [@Sendable () async throws -> String?] = [
            {
                try await Task.sleep(for: .milliseconds(150))
                return "first"
            },
            { "second" },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == "first")
        #expect(result.errors.isEmpty)
    }

    @Test func skipsFailuresAndEmptyAnswers() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { throw Failure() },
            { nil },
            { 3 },
            { 4 },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == 3)
        #expect(result.errors.count == 1)
    }

    @Test func doesNotWaitForLaterAttempts() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { 1 },
            {
                // cancelled once the first has answered
                try await Task.sleep(for: .seconds(30))
                return 2
            },
        ]
        let clock = ContinuousClock()
        let started = clock.now
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == 1)
        #expect(clock.now - started < .seconds(10))
    }

    @Test func nothingFoundReturnsEveryError() async {
        let attempts: [@Sendable () async throws -> Int?] = [
            { throw Failure() },
            { nil },
            { throw Failure() },
        ]
        let result = await Catalog.firstSuccess(attempts)
        #expect(result.value == nil)
        #expect(result.errors.count == 2)
        let none = await Catalog.firstSuccess([@Sendable () async throws -> Int?]())
        #expect(none.value == nil)
        #expect(none.errors.isEmpty)
    }
}

@Suite("Merging search results")
struct FastMergeTests {
    @Test func mergeMatchesPairwiseRule() {
        let hianime = [
            Anime(id: "one-piece-100", title: "One Piece", source: .hianime, path: "/one-piece-100", malID: 21),
            Anime(id: "frieren-18542", title: "Frieren: Beyond Journey's End", source: .hianime, path: "/frieren-18542"),
        ]
        let heaven = [
            Anime(id: "animeheaven:fr", title: "Frieren: Beyond Journey’s End", source: .animeheaven),
            Anime(id: "animeheaven:op", title: "One Piece", source: .animeheaven),
            Anime(id: "animeheaven:other", title: "Something Else", source: .animeheaven),
        ]
        let merged = Catalog.merge([hianime, heaven])
        #expect(merged.count == 3)
        #expect(merged.map(\.title).contains("Something Else"))
        let frieren = merged.first { $0.id == "frieren-18542" }
        #expect(frieren?.sources.contains(.animeheaven) == true)
        // two shows from the same source never merge
        let same = Catalog.merge([[Anime(id: "a", title: "Same", source: .hianime),
                                   Anime(id: "b", title: "Same", source: .hianime)]])
        #expect(same.count == 2)
    }
}

#if canImport(UIKit)
@Suite("Image sizes")
struct ImageBucketTests {
    @Test func sizesSnapToSteps() {
        #expect(ImagePipeline.bucket(forPixels: 0) == 160)
        #expect(ImagePipeline.bucket(forPixels: 100) == 160)
        #expect(ImagePipeline.bucket(forPixels: 161) == 320)
        #expect(ImagePipeline.bucket(forPixels: 336) == 480)
    }

    @Test func downsamplesToTheLongerSide() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format)
        let data = renderer.pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        let image = try #require(ImagePipeline.downsample(data, maxPixels: 160))
        #expect(max(image.size.width, image.size.height) <= 160)
        #expect(ImagePipeline.downsample(Data("not an image".utf8), maxPixels: 160) == nil)
    }
}
#endif

/// Records which attempts started, and when.
private actor StartLog {
    private(set) var started: [Int] = []
    private(set) var times: [Int: Double] = [:]
    private let clock = ContinuousClock()
    private let origin = ContinuousClock().now

    func mark(_ index: Int) {
        started.append(index)
        times[index] = (clock.now - origin).inSeconds
    }
}

// timing-sensitive: off the main actor, which other tests may keep busy
@Suite("Hedged fallback")
nonisolated struct HedgedFallbackTests {
    struct Failure: Error {}

    @Test func aQuickAnswerIsNeverDoubledUp() async {
        let log = StartLog()
        let attempts: [@Sendable () async throws -> Int?] = [
            {
                await log.mark(0)
                try await Task.sleep(for: .milliseconds(50))
                return 0
            },
            {
                await log.mark(1)
                return 1
            },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .seconds(5))
        let started = await log.started
        #expect(result.value == 0)
        #expect(started == [0])
    }

    @Test func aFailureStartsTheNextAtOnce() async {
        let clock = ContinuousClock()
        let start = clock.now
        let attempts: [@Sendable () async throws -> Int?] = [
            { throw Failure() },
            { nil },
            { 3 },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .seconds(30))
        #expect(result.value == 3)
        #expect(result.errors.count == 1)
        #expect(clock.now - start < .seconds(5))
    }

    @Test func aSlowAttemptIsHedged() async {
        let log = StartLog()
        let clock = ContinuousClock()
        let start = clock.now
        let attempts: [@Sendable () async throws -> Int?] = [
            {
                await log.mark(0)
                try await Task.sleep(for: .milliseconds(800))
                throw Failure()
            },
            {
                await log.mark(1)
                try await Task.sleep(for: .milliseconds(100))
                return 1
            },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .milliseconds(150))
        let elapsed = clock.now - start
        let secondStarted = await log.times[1] ?? .infinity
        #expect(result.value == 1)
        // the backup started on the hedge timer, not after the failure…
        #expect(secondStarted < 0.6)
        // …so the answer came when the slow one failed, not 100 ms after
        #expect(elapsed < .milliseconds(1500))
    }

    @Test func anEarlierAnswerStillWinsOverTheHedge() async {
        let attempts: [@Sendable () async throws -> String?] = [
            {
                try await Task.sleep(for: .milliseconds(300))
                return "preferred"
            },
            { "backup" },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .milliseconds(20))
        #expect(result.value == "preferred")
    }

    @Test func aHangingPreferredSourceIsGivenOnlyTheGrace() async {
        let clock = ContinuousClock()
        let start = clock.now
        let attempts: [@Sendable () async throws -> String?] = [
            {
                // a host that hangs until its timeout
                try await Task.sleep(for: .seconds(30))
                return "preferred"
            },
            { "backup" },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .milliseconds(50), preferenceGrace: .milliseconds(300))
        #expect(result.value == "backup")
        #expect(clock.now - start < .seconds(5))
    }

    @Test func thePreferredSourceStillWinsWithinTheGrace() async {
        let attempts: [@Sendable () async throws -> String?] = [
            {
                try await Task.sleep(for: .milliseconds(200))
                return "preferred"
            },
            { "backup" },
        ]
        let result = await Catalog.firstSuccess(attempts, stagger: .milliseconds(20), preferenceGrace: .seconds(3))
        #expect(result.value == "preferred")
    }

    @Test func allFailingDoesNotWaitForTimers() async {
        let clock = ContinuousClock()
        let start = clock.now
        let attempts: [@Sendable () async throws -> Int?] = [{ throw Failure() }, { nil }, { throw Failure() }]
        let result = await Catalog.firstSuccess(attempts, stagger: .seconds(20))
        #expect(result.value == nil)
        #expect(result.errors.count == 2)
        #expect(clock.now - start < .seconds(5))
    }

    @Test func streamStepsInOrder() {
        let show = Anime(id: "frieren-481", title: "Frieren", source: .hianime, path: "/frieren-481", malID: 52991)
        let episode = Episode(id: "9227", number: "1", source: .hianime)
        let others = Source.allCases.filter { $0 != .hianime }.map(\.name)
        // MAL id known: the player hianime's server list points at goes first (one request fewer)
        let known = Catalog.streamPlan(for: episode, of: show, mode: .sub).map(\.name)
        #expect(known == ["MAL player", "HiAnime"] + others)
        // not known yet (a show's first play): the server list first, which reveals it
        var first = show
        first.malID = nil
        let unknown = Catalog.streamPlan(for: episode, of: first, mode: .sub).map(\.name)
        #expect(unknown == ["HiAnime"] + others)
        // a stream of the show revealed it this session: later ones skip the server list too
        let fresh = Anime(id: "memo-test-\(UUID().uuidString)", title: "Frieren", source: .hianime, path: "/frieren-481")
        #expect(Catalog.streamPlan(for: episode, of: fresh, mode: .sub).first?.name == "HiAnime")
        MALIDMemo.shared.store(52991, for: fresh.id)
        #expect(Catalog.streamPlan(for: episode, of: fresh, mode: .sub).first?.name == "MAL player")
        // another source's episode keeps its own source first
        let heaven = Anime(id: "animeheaven:ak2gr", title: "Frieren", source: .animeheaven, path: "ak2gr", malID: 52991)
        let heavenEpisode = Episode(id: "key", number: "1", source: .animeheaven)
        let fromHeaven = Catalog.streamPlan(for: heavenEpisode, of: heaven, mode: .sub).map(\.name)
        #expect(fromHeaven.prefix(2) == ["AnimeHeaven", "MAL player"])
    }

    @Test func streamFallbackOrder() {
        let show = Anime(id: "frieren-18542", title: "Frieren", source: .hianime, path: "/frieren-18542", malID: 52991)
        let episode = Episode(id: "1001", number: "1", source: .hianime)
        // own source, the MAL player, then every other source
        #expect(Catalog.streamAttempts(for: episode, of: show, mode: .sub).count == 2 + (Source.allCases.count - 1))
        // a dub skips sources without dubs
        let withoutDubs = Source.allCases.filter { !$0.hasDub && $0 != .hianime }.count
        #expect(Catalog.streamAttempts(for: episode, of: show, mode: .dub).count == 2 + (Source.allCases.count - 1) - withoutDubs)
        // no MAL player for a half episode, or a show without a MAL id
        let half = Episode(id: "1002", number: "12.5", source: .hianime)
        #expect(Catalog.streamAttempts(for: half, of: show, mode: .sub).count == 1 + (Source.allCases.count - 1))
        var unknown = show
        unknown.malID = nil
        #expect(Catalog.streamAttempts(for: episode, of: unknown, mode: .sub).count == 1 + (Source.allCases.count - 1))
    }
}

@Suite("Saved home feed and page checks")
struct SavedFeedTests {
    @Test func homeFeedRoundTrips() throws {
        let show = Anime(id: "one-piece-100", title: "One Piece", source: .hianime, path: "/one-piece-100", malID: 21,
                         poster: URL(string: "https://example.com/p.jpg"))
        let item = BrowseItem(anime: show, type: "TV", sub: 1100, dub: 1080, episodes: nil, isAdult: false, rank: 1)
        var feed = HomeFeed()
        feed.spotlight = [SpotlightItem(item: item, banner: URL(string: "https://example.com/b.jpg"), synopsis: "Pirates.", aired: "Fall 1999")]
        feed.sections = [HomeFeed.Section(title: "Trending Now", items: [item], category: .trending),
                         HomeFeed.Section(title: "Top 10 Airing", items: [item, item], category: nil, isRanked: true)]

        let decoded = try JSONDecoder().decode(HomeFeed.self, from: JSONEncoder().encode(feed))
        #expect(decoded.spotlight == feed.spotlight)
        #expect(decoded.sections.count == 2)
        #expect(decoded.sections.first?.category == .trending)
        #expect(decoded.sections.map(\.isRanked) == [false, true])
        #expect(decoded.sections.last?.items.count == 2)
        #expect(decoded.sections.first?.items.first?.anime.malID == 21)
    }

    @Test func cloudflarePageIsSpottedCheaply() {
        let interstitial = "<!DOCTYPE html><html lang=\"en-US\"><head><title>Just a moment...</title></head><body></body></html>"
        #expect(ProviderHTTP.isCloudflareInterstitial(interstitial))
        #expect(ProviderHTTP.isCloudflareInterstitial(interstitial.uppercased()))
        let page = "<html><head><title>Frieren - Watch</title></head><body>" + String(repeating: "<div>x</div>", count: 50_000) + "</body></html>"
        #expect(!ProviderHTTP.isCloudflareInterstitial(page))
    }
}

@Suite("History order")
struct HistoryOrderTests {
    @Test func mostRecentFirstWithoutSorting() {
        let url = URL.temporaryDirectory.appending(path: "order-\(UUID().uuidString).json")
        let history = HistoryStore(fileURL: url)
        let a = Anime(id: "a", title: "A"), b = Anime(id: "b", title: "B"), c = Anime(id: "c", title: "C")
        for show in [a, b, c] { history.record(show, episode: Episode(id: "1", number: "1"), mode: .sub) }
        #expect(history.recent.map { $0.anime.id } == ["c", "b", "a"])
        // watching an older show moves it to the front
        history.record(a, episode: Episode(id: "2", number: "2"), mode: .sub)
        #expect(history.recent.map { $0.anime.id } == ["a", "c", "b"])
        #expect(history.entry(for: a)?.lastEpisode == "2")
        // and the order survives a reload
        history.saveNow()
        let reloaded = HistoryStore(fileURL: url)
        #expect(reloaded.recent.map { $0.anime.id } == ["a", "c", "b"])
    }
}

@Suite("Saved home feed on disk")
struct SavedFeedDiskTests {
    @Test func feedIsSavedAndReadBack() async throws {
        let file = URL.temporaryDirectory.appending(path: "feed-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let show = Anime(id: "frieren-481", title: "Frieren", source: .hianime)
        var feed = HomeFeed()
        feed.sections = [HomeFeed.Section(title: "Trending Now", items: [BrowseItem(anime: show, type: "TV", episodes: 28)], category: .trending)]
        #expect(await BrowseStore.saved(from: file) == nil)
        BrowseStore.save(feed, to: file)
        // written in the background (at utility priority: a busy Simulator can take a while)
        var readBack: HomeFeed?
        for _ in 0..<300 where readBack == nil {
            try await Task.sleep(for: .milliseconds(100))
            readBack = await BrowseStore.saved(from: file)
        }
        let ids = readBack?.sections.first?.items.map { $0.anime.id }
        #expect(ids == ["frieren-481"])
        // an empty feed is never saved over a good one
        BrowseStore.save(HomeFeed(), to: file)
        try await Task.sleep(for: .milliseconds(300))
        let stillThere = await BrowseStore.saved(from: file)
        #expect(stillThere?.sections.first?.items.count == 1)
    }
}

@Suite("Filling a source's gaps")
struct GapFillingTests {
    /// AnimeHeaven's One Piece (2026-12-09): 1–130 and 1033–1180, nothing between.
    static func heavenOnePiece() -> [Episode] {
        (Array(1...130) + Array(1033...1180)).map {
            Episode(id: "heaven-\($0)", number: $0 < 100 ? String(format: "%02d", $0) : String($0), source: .animeheaven)
        }
    }

    @Test func findsHolesInsideTheListOnly() {
        #expect(Catalog.missingNumbers(in: Self.heavenOnePiece()).count == 1032 - 130)
        let season = (25...48).map { Episode(id: "\($0)", number: String($0)) }
        #expect(Catalog.missingNumbers(in: season).isEmpty) // a season numbered 25–48 isn't missing 1–24
        let small = ["1", "2", "4", "5", "5.5", "7"].map { Episode(id: $0, number: $0) }
        #expect(Catalog.missingNumbers(in: small) == [3, 6])
        #expect(Catalog.missingNumbers(in: []).isEmpty)
    }

    @Test func fillsEachHoleOnceFromTheOtherSource() {
        let hianime = (1...1180).map { Episode(id: "hi-\($0)", number: String($0), source: .hianime) }
        let merged = Catalog.filling(Self.heavenOnePiece(), with: hianime + hianime)
        let numbers = merged.compactMap(\.integerNumber)
        #expect(merged.count == 1180)
        #expect(numbers == Array(1...1180))
        // the source's own episodes stay; only the gap comes from elsewhere
        #expect(merged[0].source == .animeheaven)
        #expect(merged[129].source == .animeheaven)
        #expect(merged[130].source == .hianime)
        #expect(merged[1031].source == .hianime)
        #expect(merged[1032].source == .animeheaven)
        #expect(Catalog.missingNumbers(in: merged).isEmpty)
    }

    @Test func aCompleteListIsLeftAlone() {
        let full = (1...28).map { Episode(id: "\($0)", number: String($0), source: .animeheaven) }
        let other = (1...28).map { Episode(id: "x\($0)", number: String($0), source: .hianime) }
        #expect(Catalog.filling(full, with: other) == full)
    }
}
