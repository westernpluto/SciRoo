import Foundation
import Testing
@testable import SciRoo

@Suite("Combined sources")
struct CombinedSourcesTests {
    /// hianime's real search page and the Miruro fixture, searched for "frieren".
    static var hianime: [Anime] { HiAnime.parseSearchResults(LiveShapeTests.searchPage) }
    static var miruro: [Anime] { Miruro.parseSearchResults(MiruroTests.searchPage) }

    @Test func mergeListsEachShowOnce() throws {
        let merged = Catalog.merge([Self.hianime, Self.miruro])
        #expect(merged.map(\.id) == ["frieren-beyond-journeys-end-481", "frieren-beyond-journeys-end-season-2-808", "miruro:x99"])

        // season 1: English title on both
        let first = merged[0]
        #expect(first.sources == [.hianime, .miruro])
        #expect(first.malID == 52991)
        let onMiruro = try #require(first.listing(on: .miruro))
        #expect(onMiruro.id == "miruro:154587")
        #expect(onMiruro.path == "154587")
        #expect(onMiruro.source == .miruro)

        // season 2: hianime's romanized name matches Miruro's romaji title
        #expect(merged[1].sources == [.hianime, .miruro])
        #expect(merged[1].listing(on: .miruro)?.id == "miruro:182255")
        #expect(merged[1].malID == 59978)

        // only on Miruro
        #expect(merged[2].sources == [.miruro])
    }

    @Test func preferredSourceOrdersTheList() {
        let merged = Catalog.merge([Self.miruro, Self.hianime])
        #expect(merged.map(\.id) == ["miruro:154587", "miruro:182255", "miruro:x99"])
        #expect(merged[0].listing(on: .hianime)?.id == "frieren-beyond-journeys-end-481")
    }

    @Test func titlesNormalize() {
        #expect(Anime.matchKey("Frieren: Beyond Journey’s End") == Anime.matchKey("Frieren: Beyond Journey's End"))
        #expect(Anime.matchKey("Sousou no Frieren 2nd Season") == Anime.matchKey("Sousou no Frieren Season 2"))
        #expect(Anime.matchKey("Bōken no Owari") == "boken no owari")
        #expect(Anime.matchKey("Tom & Jerry") == "tom and jerry")
        #expect(Anime.matchKey("  ") == "")
    }

    @Test func malIDsWinOverTitles() {
        let show = Anime(id: "a-1", title: "Some Show", malID: 100)
        let renamed = Anime(id: "miruro:9", title: "Completely Different Name", source: .miruro, malID: 100)
        let sameTitleOtherShow = Anime(id: "miruro:10", title: "Some Show", source: .miruro, malID: 200)
        #expect(Catalog.bestMatch(for: show, in: [sameTitleOtherShow, renamed])?.id == "miruro:9")
        #expect(Catalog.bestMatch(for: show, in: [sameTitleOtherShow]) == nil)
        #expect(!Catalog.isSameShow(show, sameTitleOtherShow))
        // two shows from the same source are never merged
        #expect(!Catalog.isSameShow(show, Anime(id: "a-2", title: "Some Show")))
    }

    @Test func mergeFillsWhatsMissing() {
        var show = Anime(id: "x-1", title: "X")
        show.merge(Anime(id: "miruro:5", title: "X", source: .miruro, path: "p5", malID: 7,
                         poster: URL(string: "https://img.example/x.jpg"), altTitles: ["Ekkusu"]))
        #expect(show.malID == 7)
        #expect(show.poster?.host() == "img.example")
        #expect(show.links == [SourceLink(source: .miruro, id: "miruro:5", path: "p5")])
        #expect(show.altTitles == ["Ekkusu"])
        // merging again adds nothing
        show.merge(Anime(id: "miruro:5", title: "X", source: .miruro))
        #expect(show.links.count == 1)
    }

    @Test func sourceOrder() {
        var show = Anime(id: "x-1", title: "X")
        #expect(Catalog.order(for: show, preferring: .hianime) == [.hianime, .miruro, .animeheaven, .animegg])
        #expect(Catalog.order(for: show, preferring: .miruro) == [.miruro, .hianime, .animeheaven, .animegg])
        // the show's known sources come before ones it hasn't been found on
        show.links = [SourceLink(source: .animegg, id: "animegg:x")]
        #expect(Catalog.order(for: show, preferring: .miruro) == [.miruro, .hianime, .animegg, .animeheaven])
    }

    @Test func malKeyedPlayerURLs() {
        let urls = HiAnime.embedURLs(malID: 52991, episode: 1, mode: .sub)
        #expect(urls.map { $0.path() } == ["/stream/mal/52991/1/sub", "/stream/mal/52991/1/sub"])
        #expect(urls.map { $0.query() } == [nil, "s=backup"])
        #expect(HiAnime.embedURLs(malID: 21, episode: 1100, mode: .dub).first?.path() == "/stream/mal/21/1100/dub")
    }

    @Test func episodeNumbersMatchAcrossSources() {
        let hianime = Episode(id: "9227", number: "1")
        #expect(hianime.isSameNumber(as: Episode(id: "1", number: "1", source: .miruro)))
        #expect(hianime.isSameNumber(as: Episode(id: "1.0", number: "1.0", source: .miruro)))
        #expect(!Episode(id: "1", number: "12.5").isSameNumber(as: Episode(id: "2", number: "12")))
    }

    @Test func storedShowsKeepTheirLinks() throws {
        var show = Anime(id: "frieren-481", title: "Frieren")
        show.links = [SourceLink(source: .miruro, id: "miruro:154587", path: "154587")]
        let decoded = try JSONDecoder().decode(Anime.self, from: JSONEncoder().encode(show))
        #expect(decoded.links == show.links)
        let old = try JSONDecoder().decode(Anime.self, from: Data(#"{"id":"a","title":"A"}"#.utf8))
        #expect(old.links.isEmpty && old.altTitles.isEmpty)
    }
}
