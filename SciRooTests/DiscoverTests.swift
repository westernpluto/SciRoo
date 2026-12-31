import Foundation
import Testing
@testable import SciRoo

@Suite("What to watch, from AniList")
struct DiscoverTests {
    /// AniList's answer to the home page's query (2026-12-09), trimmed to a few shows a list.
    static let home = Data(#"""
    {"data":{
     "trending":{"media":[
      {"id":21,"idMal":21,"format":"TV","episodes":null,"status":"RELEASING","title":{"english":"ONE PIECE","romaji":"ONE PIECE"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/op.jpg"},"studios":{"nodes":[{"name":"Toei Animation"}]},"startDate":{"year":1999,"month":10},"nextAiringEpisode":{"airingAt":1765670400,"episode":1156},
       "bannerImage":"https://img.anili.st/op-banner.jpg","description":"Gold Roger was known as the Pirate King.<br><br>(Source: Crunchyroll)"},
      {"id":180745,"idMal":59978,"format":"TV","episodes":12,"status":"RELEASING","title":{"english":"Black Clover Season 2","romaji":"Black Clover 2"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/bc2.jpg"},"startDate":{"year":2026,"month":10},"nextAiringEpisode":{"airingAt":1765760400,"episode":10},
       "bannerImage":null,"description":"Asta returns."},
      {"id":97940,"idMal":34572,"format":"TV","episodes":170,"status":"FINISHED","title":{"english":"Black Clover","romaji":"Black Clover"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/bc.jpg"},"startDate":{"year":2017,"month":10},"nextAiringEpisode":null,
       "bannerImage":"https://img.anili.st/bc-banner.jpg","description":""}
     ]},
     "season":{"media":[
      {"id":180745,"idMal":59978,"format":"TV","episodes":12,"status":"RELEASING","title":{"english":"Black Clover Season 2","romaji":"Black Clover 2"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/bc2.jpg"},"startDate":{"year":2026,"month":10},"nextAiringEpisode":{"airingAt":1765760400,"episode":10}}
     ]},
     "top":{"media":[
      {"id":180745,"idMal":59978,"format":"TV","episodes":12,"status":"RELEASING","title":{"english":"Black Clover Season 2"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/bc2.jpg"}},
      {"id":21,"idMal":21,"format":"TV","episodes":null,"status":"RELEASING","title":{"english":"ONE PIECE"},"synonyms":[],"coverImage":{"extraLarge":"https://img.anili.st/op.jpg"},"nextAiringEpisode":{"airingAt":1765670400,"episode":1156}}
     ]},
     "next":{"media":[]}
    }}
    """#.utf8)

    static let december = Date(timeIntervalSince1970: 1_765_281_600) // 2025-12-09: Fall, so Winter next

    @Test func theHomePageInOneAnswer() throws {
        let feed = try #require(Discover.parseHome(Self.home, now: Self.december))
        // the spotlight: trending shows with a banner, their synopses without AniList's markup
        #expect(feed.spotlight.map(\.item.anime.title) == ["ONE PIECE", "Black Clover"])
        let first = try #require(feed.spotlight.first)
        #expect(first.banner?.lastPathComponent == "op-banner.jpg")
        #expect(first.synopsis?.contains("Pirate King") == true)
        #expect(first.synopsis?.contains("<br>") == false)
        #expect(first.aired == "Fall 1999")
        #expect(feed.spotlight.last?.synopsis == nil) // an empty one is none
        // the rows, in order (an empty list isn't one); only the Top 10 is ranked
        #expect(feed.sections.map(\.title) == ["Trending Now", "Popular This Season", "Top Right Now"])
        #expect(feed.sections.map(\.category) == [.trending, .thisSeason, nil])
        #expect(feed.sections.map(\.isRanked) == [false, false, true])
        #expect(feed.sections[2].items.map(\.rank) == [1, 2])
        #expect(feed.sections[0].items.allSatisfy { $0.rank == nil })
    }

    /// As a season turns few shows are airing: the best of the last months fill the Top 10, by
    /// score; with ten airing, it's those alone.
    @Test func theTopTenIsAlwaysTen() throws {
        func show(_ id: Int, _ score: Int) -> String {
            #"{"id":\#(id),"idMal":\#(id),"format":"TV","episodes":12,"title":{"english":"Show \#(id)"},"synonyms":[],"averageScore":\#(score)}"#
        }
        func feed(airing: Int) throws -> HomeFeed {
            let top = (0..<airing).map { show($0 + 1, 90 - $0 * 2) }.joined(separator: ",")
            let lately = (0..<12).map { show($0 + 101, 89 - $0 * 2) }.joined(separator: ",")
            let answer = #"{"data":{"top":{"media":[\#(top)]},"lately":{"media":[\#(lately)]}}}"#
            return try #require(Discover.parseHome(Data(answer.utf8), now: Self.december))
        }
        let short = try #require(try feed(airing: 3).sections.first)
        #expect(short.title == "Top 10 Right Now")
        #expect(short.items.map(\.rank) == Array(1...10))
        #expect(short.items.prefix(4).map(\.anime.title) == ["Show 1", "Show 101", "Show 2", "Show 102"])
        let full = try #require(try feed(airing: 12).sections.first)
        #expect(full.title == "Top 10 Airing")
        #expect(full.items.count == 10 && full.items.allSatisfy { !$0.anime.title.hasPrefix("Show 10") || $0.anime.title == "Show 10" })
        #expect(Discover.lately(before: Self.december) == 20_250_609)
    }

    /// A listed show is AniList's: its MAL id (its series poster, no lookup) and its own id, by
    /// which it's found on the sources when opened.
    @Test func listedShowsOpenThroughTheSources() throws {
        let feed = try #require(Discover.parseHome(Self.home, now: Self.december))
        let onePiece = try #require(feed.sections.first?.items.first)
        #expect(onePiece.anime.id == "anilist:21")
        #expect(onePiece.anime.malID == 21)
        #expect(onePiece.anime.poster?.lastPathComponent == "op.jpg")
        #expect(onePiece.type == "TV")
        #expect(onePiece.episodes == 1155) // running, no total: the episodes out
        let entry = try #require(ShowInfo.Entry(listed: onePiece.anime))
        #expect(entry.anilistID == 21)
        #expect(entry.malID == 21)
        #expect(entry.title == "ONE PIECE")
        #expect(ShowInfo.Entry(listed: Anime(id: "one-piece-100", title: "One Piece")) == nil) // a source's show opens as it is
    }

    @Test func nextSeasonCrossesTheYear() {
        let query = Discover.homeQuery(now: Self.december)
        #expect(query.contains("season: FALL, seasonYear: 2025"))
        #expect(query.contains("season: WINTER, seasonYear: 2026"))
        #expect(!query.contains("Hentai"))
        #expect(query.components(separatedBy: "isAdult: false").count == 6) // all five lists // every list
    }

    @Test func listQueries() {
        let action = Discover.listQuery(.genre("Action"), kind: .all, now: Self.december)
        #expect(action.query.contains("genre: $name"))
        #expect(action.query.contains("$page: Int, $name: String"))
        #expect(action.variables == ["name": "Action"]) // a name goes as a variable, never into the query
        let isekai = Discover.listQuery(.tag("Isekai"), kind: .tv, now: Self.december)
        #expect(isekai.query.contains("tag: $name"))
        #expect(isekai.query.contains("format_in: [TV, TV_SHORT, ONA]"))
        let season = Discover.listQuery(.thisSeason, kind: .movies, now: Self.december)
        #expect(season.query.contains("season: FALL, seasonYear: 2025"))
        #expect(season.query.contains("format: MOVIE"))
        #expect(season.variables.isEmpty)
        // Movies is movies already: no second format filter
        let movies = Discover.listQuery(.movies, kind: .tv, now: Self.december)
        #expect(!movies.query.contains("format_in"))
        #expect(Discover.listQuery(.trending, kind: .all, now: Self.december).query.contains("TRENDING_DESC"))
        #expect(Discover.listQuery(.topRated, kind: .all, now: Self.december).query.contains("SCORE_DESC"))
    }

    @Test func browseHasGenresAndTags() {
        let allGenres = BrowseCategory.genres.allSatisfy { $0.isGenre }
        #expect(BrowseCategory.genres.count >= 20)
        #expect(allGenres)
        #expect(!BrowseCategory.genres.contains { ["Hentai", "Ecchi"].contains($0.title) })
        #expect(Set(BrowseCategory.genres.map(\.id)).count == BrowseCategory.genres.count)
        #expect(BrowseCategory.discover.count == 6)
        #expect(BrowseCategory.discover.allSatisfy { !$0.isGenre })
    }

    @Test func listingCaptions() {
        let movie = AnimeSchedule.Listing(anilistID: 1, title: "Suzume", format: "MOVIE", episodes: 1)
        #expect(movie.item.caption == "Movie")
        let season = AnimeSchedule.Listing(anilistID: 2, title: "Frieren", format: "TV", episodes: 28)
        #expect(season.item.caption == "TV · 28 eps")
    }

    /// Browse's tiles: every list and genre in one request, each with a show of its own.
    @Test func tileArt() throws {
        let query = Discover.artQuery([.trending, .genre("Slice of Life"), .tag("Isekai")], now: Self.december)
        #expect(query.contains("l0: Page(perPage: 6) { media(type: ANIME, isAdult: false, sort: TRENDING_DESC)"))
        #expect(query.contains("genre: \"Slice of Life\""))
        #expect(query.contains("tag: \"Isekai\""))
        #expect(!query.contains("$")) // nothing left to fill in

        func show(_ id: Int) -> String { #"{"id": \#(id), "coverImage": {"large": "https://img.anili.st/\#(id).jpg"}}"# }
        let answer = #"{"data": {"l0": {"media": [\#(show(1)), \#(show(2))]}, "l1": {"media": [\#(show(1)), \#(show(3))]}, "l2": {"media": [\#(show(3))]}, "l3": {"media": []}}}"#
        let art = Discover.parseArt(Data(answer.utf8), for: [.trending, .popular, .genre("Drama"), .genre("Music")])
        #expect(art["trending"]?.cover.lastPathComponent == "1.jpg")
        #expect(art["popular"]?.cover.lastPathComponent == "3.jpg") // not the one that's on a tile already
        #expect(art["genre/Drama"]?.cover.lastPathComponent == "3.jpg") // unless it's all there is
        #expect(art["genre/Music"] == nil)
        #expect(Discover.parseArt(Data("no".utf8), for: [.trending]).isEmpty)
    }

    /// The tiles' covers are saved: a day-old set shows at once and isn't asked for again.
    @Test func savedTileArt() async throws {
        let file = URL.temporaryDirectory.appending(path: "tile-art-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let saved = #"{"date": \#(Date.now.timeIntervalSinceReferenceDate - 3600), "art": {"trending": {"cover": "https://img.anili.st/7.jpg"}}}"#
        try Data(saved.utf8).write(to: file)
        let store = await BrowseStore()
        await store.loadArt(from: file)
        #expect(await store.art["trending"]?.cover.lastPathComponent == "7.jpg")
    }

    /// A show that's only been announced can lead AniList's trending list: Home leaves it out.
    @Test func announcedShowsDontTrendOnHome() throws {
        func show(_ id: Int, _ status: String) -> String {
            #"{"id": \#(id), "status": "\#(status)", "format": "TV", "title": {"romaji": "Show \#(id)"}, "bannerImage": "https://img.anili.st/b\#(id).jpg"}"#
        }
        let answer = #"{"data": {"trending": {"media": [\#(show(1, "NOT_YET_RELEASED")), \#(show(2, "RELEASING"))]}, "next": {"media": [\#(show(1, "NOT_YET_RELEASED"))]}}}"#
        let feed = try #require(Discover.parseHome(Data(answer.utf8), now: Self.december))
        #expect(feed.spotlight.map(\.item.anime.title) == ["Show 2"])
        #expect(feed.sections.first?.items.map(\.anime.title) == ["Show 2"])
        #expect(feed.sections.last?.items.map(\.anime.title) == ["Show 1"]) // it's still among what's coming
    }

    /// A series leads Home once, however many of its seasons are trending.
    @Test func aSeriesLeadsOnce() throws {
        func show(_ id: Int, _ title: String) -> String {
            #"{"id": \#(id), "status": "RELEASING", "format": "TV", "title": {"romaji": "\#(title)"}, "bannerImage": "https://img.anili.st/b\#(id).jpg"}"#
        }
        let answer = #"{"data": {"trending": {"media": [\#(show(1, "Black Clover Season 2")), \#(show(2, "Bleach")), \#(show(3, "Black Clover"))]}}}"#
        let feed = try #require(Discover.parseHome(Data(answer.utf8), now: Self.december))
        #expect(feed.spotlight.map(\.item.anime.title) == ["Black Clover Season 2", "Bleach"])
    }
}
