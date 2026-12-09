import Foundation
import Testing
@testable import SciRoo

@Suite("Series covers for listings")
struct SeriesArtTests {
    /// AniList's best matches (2026-12-09), trimmed: a later season, a movie, a show whose
    /// prequel is a short, and a title it doesn't know.
    static let search = Data(#"""
    {"data":{
     "m0":{"media":[
      {"id":182255,"format":"TV","title":{"english":"Frieren: Beyond Journey’s End Season 2","romaji":"Sousou no Frieren 2nd Season"},"synonyms":[],"coverImage":{"extraLarge":"https://img/182255.jpg"},
       "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":154587,"type":"ANIME","format":"TV"}}]}},
      {"id":206425,"format":"ONA","title":{"english":null,"romaji":"Sousou no Frieren: ●● no Mahou Part 3"},"synonyms":[],"coverImage":{"extraLarge":"https://img/206425.jpg"},
       "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":189513,"type":"ANIME","format":"ONA"}}]}}]},
     "m1":{"media":[
      {"id":171627,"format":"MOVIE","title":{"english":"Chainsaw Man – The Movie: Reze Arc","romaji":"Chainsaw Man Movie: Reze-hen"},"synonyms":[],"coverImage":{"extraLarge":"https://img/171627.jpg"},
       "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":127230,"type":"ANIME","format":"TV"}},{"relationType":"ADAPTATION","node":{"id":1,"type":"MANGA","format":"MANGA"}}]}}]},
     "m2":{"media":[
      {"id":21,"format":"TV","title":{"english":"ONE PIECE","romaji":"ONE PIECE"},"synonyms":[],"coverImage":{"extraLarge":"https://img/21.jpg"},
       "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":167404,"type":"ANIME","format":"ONA"}}]}}]},
     "m3":{"media":[]}
    }}
    """#.utf8)

    @Test func readsEachTitlesMatches() throws {
        let pages = try #require(SeriesArt.parseSearch(Self.search, count: 4))
        #expect(pages.map(\.count) == [2, 1, 1, 0])
        #expect(pages[0][0].prequels == [.init(id: 154587, format: "TV")])
        #expect(pages[1][0].prequels.count == 1) // the manga isn't a prequel
        #expect(pages[0][0].cover == URL(string: "https://img/182255.jpg"))
        #expect(SeriesArt.parseSearch(Data("{}".utf8), count: 1) == nil)
    }

    @Test func matchesByNameOnly() throws {
        let pages = try #require(SeriesArt.parseSearch(Self.search, count: 4))
        let frieren = SeriesArt.Lookup(Anime(id: "a", title: "Frieren: Beyond Journey's End Season 2"))
        #expect(SeriesArt.match(frieren, in: pages[0])?.id == 182255) // not the mini-anime
        let reze = SeriesArt.Lookup(Anime(id: "b", title: "Chainsaw Man – The Movie: Reze Arc"))
        #expect(SeriesArt.match(reze, in: pages[1])?.id == 171627)
        let other = SeriesArt.Lookup(Anime(id: "c", title: "Frieren"))
        #expect(SeriesArt.match(other, in: pages[0]) == nil) // close isn't enough: it keeps its own
    }

    @Test func upToTheFirstSeason() throws {
        let pages = try #require(SeriesArt.parseSearch(Self.search, count: 4))
        #expect(SeriesArt.next(after: pages[0][0]) == 154587) // season 2 → season 1
        #expect(SeriesArt.next(after: pages[1][0]) == 127230) // the movie → its series
        #expect(SeriesArt.next(after: pages[2][0]) == nil)    // a TV series' first season, whatever short came before
        let ona = SeriesArt.Node(id: 1, format: "ONA", cover: nil, keys: [], prequels: [.init(id: 2, format: "ONA")])
        #expect(SeriesArt.next(after: ona) == 2)
        let movie = SeriesArt.Node(id: 3, format: "MOVIE", cover: URL(string: "https://img/3.jpg"), keys: [],
                                   prequels: [.init(id: 4, format: "MOVIE")])
        #expect(SeriesArt.next(after: movie) == 4) // a run of movies: up it, looking for a season
        // a run of movies with no season at its start: each keeps its own
        let first = SeriesArt.Node(id: 4, format: "MOVIE", cover: URL(string: "https://img/4.jpg"), keys: [], prequels: [])
        #expect(SeriesArt.cover(of: movie, root: first) == URL(string: "https://img/3.jpg"))
        let season = SeriesArt.Node(id: 5, format: "TV", cover: URL(string: "https://img/5.jpg"), keys: [], prequels: [])
        #expect(SeriesArt.cover(of: movie, root: season) == URL(string: "https://img/5.jpg"))
    }

    @Test func searchesWithoutMarkers() {
        #expect(SeriesArt.Lookup.searchable("Jujutsu Kaisen (TV)") == "Jujutsu Kaisen")
        #expect(SeriesArt.Lookup.searchable("Kaguya-sama (Dub)") == "Kaguya-sama")
        #expect(SeriesArt.Lookup.searchable("Steins;Gate 0") == "Steins;Gate 0")
        let request = SeriesArt.searchQuery(["A", "B"])
        #expect(request.variables == ["s0": "A", "s1": "B"])
        #expect(request.query.contains("m1: Page(perPage: 3) { media(search: $s1"))
    }

    /// After "too many requests", a request that can't wait fails at once (no request made).
    @Test func aRateLimitStopsBackgroundLookups() async {
        let gate = AniListGate()
        #expect(gate.blockedUntil < .now)
        gate.block(for: 30)
        #expect(gate.blockedUntil.timeIntervalSinceNow > 25)
        gate.block(for: 5) // never shortened
        #expect(gate.blockedUntil.timeIntervalSinceNow > 25)
        gate.block(for: 10_000) // capped
        #expect(gate.blockedUntil.timeIntervalSinceNow <= 120)
    }

    @Test func looseKeysIgnoreThe() {
        let lookup = SeriesArt.Lookup(Anime(id: "a", title: "Attack on Titan: The Final Season Part 2"))
        let node = SeriesArt.Node(id: 1, format: "TV", cover: nil,
                                  keys: SeriesArt.loose([Anime.matchKey("Attack on Titan Final Season Part 2")]), prequels: [])
        #expect(SeriesArt.match(lookup, in: [node])?.id == 1)
    }
}
