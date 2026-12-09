import Foundation
import Testing
@testable import SciRoo

@Suite("Series posters for listings")
struct SeriesPostersTests {
    /// AniList's best matches (2026-12-09), trimmed: a later season, a mini-anime ahead of the
    /// show, a movie named without "Movie", and a title it doesn't know.
    static let search = Data(#"""
    {"data":{
     "m0":{"media":[{"idMal":59978,"format":"TV","title":{"english":"Frieren: Beyond Journey’s End Season 2","romaji":"Sousou no Frieren 2nd Season"},"synonyms":[]}]},
     "m1":{"media":[{"idMal":null,"format":"ONA","title":{"english":null,"romaji":"Sousou no Frieren: ●● no Mahou"},"synonyms":["Frieren Mini Anime"]},
                    {"idMal":52991,"format":"TV","title":{"english":"Frieren: Beyond Journey’s End","romaji":"Sousou no Frieren"},"synonyms":[]}]},
     "m2":{"media":[{"idMal":48561,"format":"MOVIE","title":{"english":"JUJUTSU KAISEN 0","romaji":"Gekijouban Jujutsu Kaisen 0"},"synonyms":["Jujutsu Kaisen 0"]}]},
     "m3":{"media":[]}
    }}
    """#.utf8)

    @Test func namesOnly() throws {
        let pages = try #require(SeriesPosters.parseSearch(Self.search, count: 4))
        #expect(pages.map(\.count) == [1, 2, 1, 0])
        func id(_ title: String, _ page: Int) -> Int? { SeriesPosters.match(SeriesPosters.Lookup(Anime(id: "x", title: title)), in: pages[page])?.malID }
        #expect(id("Frieren: Beyond Journey's End Season 2", 0) == 59978)
        #expect(id("Frieren: Beyond Journey's End", 1) == 52991)     // past the mini-anime
        #expect(id("Jujutsu Kaisen 0 Movie", 2) == 48561)           // a movie, without the word
        #expect(id("Frieren", 1) == nil)                             // close isn't enough
        #expect(SeriesPosters.parseSearch(Data("{}".utf8), count: 1) == nil)
    }

    @Test func requests() {
        #expect(SeriesPosters.Lookup.searchable("Jujutsu Kaisen (TV)") == "Jujutsu Kaisen")
        #expect(SeriesPosters.Lookup.searchable("Steins;Gate 0") == "Steins;Gate 0")
        let request = SeriesPosters.searchQuery(["A", "B"])
        #expect(request.variables == ["s0": "A", "s1": "B"])
        #expect(request.query.contains("m1: Page(perPage: 3) { media(search: $s1"))
        // "the" doesn't stand in the way: AniList's "Attack on Titan Final Season"
        let lookup = SeriesPosters.Lookup(Anime(id: "a", title: "Attack on Titan: The Final Season"))
        let candidate = SeriesPosters.Candidate(malID: 40028, format: "TV",
                                                keys: SeriesPosters.loose([Anime.matchKey("Attack on Titan Final Season")]))
        #expect(SeriesPosters.match(lookup, in: [candidate])?.malID == 40028)
    }

    @Test func thumbnails() {
        #expect(SeriesPosters.thumbnail(URL(string: "https://artworks.thetvdb.com/banners/v4/series/424536/posters/64e6a8b95dfad.jpg")!)
                == URL(string: "https://artworks.thetvdb.com/banners/v4/series/424536/posters/64e6a8b95dfad_t.jpg"))
        #expect(SeriesPosters.thumbnail(URL(string: "https://artworks.thetvdb.com/banners/posters/267440-16.jpg")!)
                == URL(string: "https://artworks.thetvdb.com/banners/posters/267440-16_t.jpg"))
        let elsewhere = URL(string: "https://hianime.fm/storage/media/2026/08/attack-on-titan.webp")!
        #expect(SeriesPosters.thumbnail(elsewhere) == elsewhere)
    }
}
