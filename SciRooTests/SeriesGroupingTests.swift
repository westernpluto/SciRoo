import Foundation
import Testing
@testable import SciRoo

@Suite("Search: one result per series")
struct SeriesGroupingTests {
    /// AniList's answer for "eminence in shadow" (2026-12-09), trimmed: two seasons and a movie
    /// in one sequel chain, and a shorts series linked to it only as a side story.
    static let anilist = Data(#"""
    {"data":{"Page":{"media":[
     {"id":130298,"idMal":48316,"format":"TV","title":{"english":"The Eminence in Shadow","romaji":"Kage no Jitsuryokusha ni Naritakute!"},"synonyms":[],"startDate":{"year":2022,"month":10,"day":5},"coverImage":{"extraLarge":"https://img.anili.st/s1.jpg","large":"https://img.anili.st/s1-small.jpg"},
      "relations":{"edges":[{"relationType":"ADAPTATION","node":{"id":108428,"type":"MANGA"}},{"relationType":"SIDE_STORY","node":{"id":156001,"type":"ANIME"}},{"relationType":"SEQUEL","node":{"id":161964,"type":"ANIME"}}]}},
     {"id":161964,"idMal":54595,"format":"TV","title":{"english":"The Eminence in Shadow Season 2","romaji":"Kage no Jitsuryokusha ni Naritakute! 2nd Season"},"synonyms":[],"startDate":{"year":2023,"month":10,"day":4},"coverImage":{"extraLarge":"https://img.anili.st/s2.jpg"},
      "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":130298,"type":"ANIME"}},{"relationType":"SEQUEL","node":{"id":171952,"type":"ANIME"}}]}},
     {"id":171952,"idMal":57584,"format":"MOVIE","title":{"english":"The Eminence in Shadow: Lost Echoes","romaji":"Kage no Jitsuryokusha ni Naritakute! Movie: Zankyou-hen"},"synonyms":[],"startDate":{"year":2027,"month":5,"day":null},"coverImage":{"extraLarge":"https://img.anili.st/movie.jpg"},
      "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":161964,"type":"ANIME"}}]}},
     {"id":156001,"idMal":53406,"format":"ONA","title":{"english":"Em-Shade! Shorts","romaji":"Kage no Jitsuryokusha ni Naritakute! Mini"},"synonyms":[],"startDate":{"year":2022,"month":10,"day":26},
      "relations":{"edges":[{"relationType":"PARENT","node":{"id":130298,"type":"ANIME"}},{"relationType":"SEQUEL","node":{"id":169929,"type":"ANIME"}}]}},
     {"id":169929,"idMal":56842,"format":"TV_SHORT","title":{"english":"Em-Shade! Shorts Season 2","romaji":"Kage no Jitsuryokusha ni Naritakute! Mini 2nd Season"},"synonyms":[],"startDate":{"year":2023,"month":10,"day":5},
      "relations":{"edges":[{"relationType":"PREQUEL","node":{"id":156001,"type":"ANIME"}}]}}
    ]}}}
    """#.utf8)

    /// The combined search, as the sources answered it the same day: both seasons on three
    /// sources, the movie on HiAnime only, and AnimeGG's separate dub listing.
    static let results: [Anime] = [
        Anime(id: "the-eminence-in-shadow-417", title: "The Eminence in Shadow",
              altTitles: ["Kage no Jitsuryokusha ni Naritakute!"]),
        Anime(id: "the-eminence-in-shadow-season-2-553", title: "The Eminence in Shadow Season 2",
              altTitles: ["Kage no Jitsuryokusha ni Naritakute! 2nd Season"]),
        Anime(id: "the-eminence-in-shadow-lost-echoes-691", title: "The Eminence in Shadow: Lost Echoes",
              altTitles: ["Kage no Jitsuryokusha ni Naritakute! Movie: Zankyou-hen"]),
        Anime(id: "animegg:kage-no-jitsuryokusha-ni-naritakute-dub", title: "Kage no Jitsuryokusha ni Naritakute! (Dub)",
              source: .animegg, altTitles: ["The Eminence in Shadow, 陰の実力者になりたくて！"]),
    ]

    static var index: SeriesIndex { SeriesGrouping.parseIndex(anilist)! }

    @Test func sequelsAndPrequelsAreOneSeries() throws {
        let index = try #require(SeriesGrouping.parseIndex(Self.anilist))
        let series = Dictionary(uniqueKeysWithValues: index.shows.map { ($0.anilistID, $0.series) })
        #expect(series[130298] == series[161964])
        #expect(series[161964] == series[171952])
        #expect(series[156001] == series[169929])
        #expect(series[156001] == series[130298]) // the shorts are a side story of the series: part of it
        let shorts = try #require(index.shows.first { $0.anilistID == 156001 })
        #expect(!shorts.isSeason) // a side-story ONA: a special, not a season
        #expect(SeriesGrouping.parseIndex(Data("{}".utf8)) == nil)
    }

    @Test func aSeriesIsListedOnce() {
        let hits = SeriesGrouping.group(Self.results, index: Self.index, query: "eminence in shadow")
        #expect(hits.count == 1)
        #expect(hits.first?.anime.id == "the-eminence-in-shadow-417") // the first season
        #expect(hits.first?.members.count == 4)
        #expect(hits.first?.summary == "2 seasons · Movie")
    }

    @Test func theResultIsWhatTheSearchNames() {
        let second = SeriesGrouping.group(Self.results, index: Self.index, query: "Eminence in Shadow 2nd Season")
        #expect(second.map(\.anime.id) == ["the-eminence-in-shadow-season-2-553"])
        let movie = SeriesGrouping.group(Self.results, index: Self.index, query: "lost echoes")
        #expect(movie.map(\.anime.id) == ["the-eminence-in-shadow-lost-echoes-691"])
        let romaji = SeriesGrouping.group(Self.results, index: Self.index, query: "kage no jitsuryokusha")
        #expect(romaji.map(\.anime.id) == ["the-eminence-in-shadow-417"])
    }

    /// Watching season 2: the result still reads "The Eminence in Shadow" (a search result is the
    /// series), and opens season 2, saying so.
    @Test func itOpensTheSeasonBeingWatched() {
        let hits = SeriesGrouping.group(Self.results, index: Self.index, query: "eminence in shadow") { anime in
            anime.id == "the-eminence-in-shadow-season-2-553" ? 0 : nil
        }
        #expect(hits.map(\.face.title) == ["The Eminence in Shadow"])
        #expect(hits.map(\.anime.id) == ["the-eminence-in-shadow-season-2-553"])
        #expect(hits.first?.continues == "Season 2")
        // not watching anything of it: it opens what it shows
        let fresh = SeriesGrouping.group(Self.results, index: Self.index, query: "eminence in shadow")
        #expect(fresh.first?.anime == fresh.first?.face)
        #expect(fresh.first?.continues == nil)
    }

    /// AnimeHeaven first (its titles lead the merged list): still the first season, by name.
    @Test func whicheverSourceLeadsTheFirstSeasonIsTheFace() {
        let results = [
            Anime(id: "animeheaven:l6i7s", title: "The Eminence in Shadow 2nd Season", source: .animeheaven),
            Anime(id: "animeheaven:xtdd0", title: "The Eminence in Shadow", source: .animeheaven),
            Self.results[2],
        ]
        let hits = SeriesGrouping.group(results, index: Self.index, query: "The Eminence in Shadow")
        #expect(hits.map(\.face.title) == ["The Eminence in Shadow"])
        let unknown = SeriesGrouping.group(results, index: Self.index, query: "kage jitsuryokusha")
        #expect(unknown.map(\.face.title) == ["The Eminence in Shadow"]) // AniList's romaji names it
    }

    /// Cards keep the sites' own posters (their title-card art): the series' card its first
    /// season's, whichever season it opens; AniList's cover only for a listing without one.
    @Test func cardsKeepTheSitesPosters() {
        var results = Self.results
        results[0].poster = URL(string: "https://cdn.site/s1.jpg")
        results[1].poster = URL(string: "https://cdn.site/s2.jpg")
        let watchingS2 = SeriesGrouping.group(results, index: Self.index, query: "eminence in shadow") { anime in
            anime.id == "the-eminence-in-shadow-season-2-553" ? 0 : nil
        }
        #expect(watchingS2.first?.face.poster == URL(string: "https://cdn.site/s1.jpg"))
        #expect(watchingS2.first?.anime.poster == URL(string: "https://cdn.site/s2.jpg"))
        // the movie's listing has no poster in this fixture: AniList's cover stands in
        let movie = SeriesGrouping.group(results, index: Self.index, query: "lost echoes")
        #expect(movie.first?.face.poster == URL(string: "https://img.anili.st/movie.jpg"))
    }

    /// One Piece's movies and specials the sites name their own way (AniList doesn't know "One
    /// Piece Movie 1" by that name) still fold into it; Gundam's other series don't.
    @Test func moviesAndSpecialsByName() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 21, malID: 21, keys: ["one piece"], format: "TV", start: 1999_10_20, series: 21),
            .init(anilistID: 80, malID: 80, keys: ["mobile suit gundam"], format: "TV", start: 1979_04_07, series: 80),
        ])
        let results = ["One Piece", "One Piece Movie 1", "One Piece: Episode of Skypiea", "One Piece 3D: Strawhat Chase",
                       "One Piece Film: Strong World Episode 0", "One Piece Fan Letter",
                       "Mobile Suit Gundam", "Mobile Suit Gundam Wing", "Mobile Suit Gundam 00"]
            .map { Anime(id: $0, title: $0) }
        let hits = SeriesGrouping.group(results, index: index, query: "")
        #expect(hits.first?.members.count == 5) // the series and its four
        #expect(hits.map(\.face.title) == ["One Piece", "One Piece Fan Letter", "Mobile Suit Gundam",
                                             "Mobile Suit Gundam Wing", "Mobile Suit Gundam 00"])
    }

    /// AniList links "Cyberpunk: Edgerunners 2" to the first only as OTHER (a new story), but it's
    /// the same show by name (TheTVDB has them as seasons 1 and 2): one series, two seasons. The
    /// music video linked the same way isn't.
    @Test func anotherSeasonByName() throws {
        let answer = Data(#"""
        {"data":{"Page":{"media":[
         {"id":120377,"idMal":42310,"format":"ONA","episodes":10,"title":{"english":"Cyberpunk: Edgerunners","romaji":"Cyberpunk: Edgerunners"},"synonyms":[],"startDate":{"year":2022},
          "relations":{"edges":[{"relationType":"CHARACTER","node":{"id":154591,"type":"ANIME","format":"MUSIC","title":{"romaji":"Let You Down"}}},
                                {"relationType":"OTHER","node":{"id":195539,"type":"ANIME","format":"ONA","title":{"english":"Cyberpunk: Edgerunners 2","romaji":"Cyberpunk: Edgerunners 2"}}}]}},
         {"id":195539,"idMal":61990,"format":"ONA","episodes":10,"title":{"english":"Cyberpunk: Edgerunners 2","romaji":"Cyberpunk: Edgerunners 2"},"synonyms":[],"startDate":{"year":2026},
          "relations":{"edges":[{"relationType":"OTHER","node":{"id":120377,"type":"ANIME","format":"ONA","title":{"english":"Cyberpunk: Edgerunners","romaji":"Cyberpunk: Edgerunners"}}}]}},
         {"id":154591,"idMal":53013,"format":"MUSIC","episodes":1,"title":{"english":null,"romaji":"Let You Down"},"synonyms":[],"startDate":{"year":2022},
          "relations":{"edges":[{"relationType":"OTHER","node":{"id":120377,"type":"ANIME","format":"ONA","title":{"romaji":"Cyberpunk: Edgerunners"}}}]}}
        ]}}}
        """#.utf8)
        let index = try #require(SeriesGrouping.parseIndex(answer))
        let series = Dictionary(uniqueKeysWithValues: index.shows.map { ($0.anilistID, $0.series) })
        #expect(series[120377] == series[195539])
        #expect(series[154591] != series[120377]) // its music video, by another name
        let seasons = index.shows.filter { $0.series == series[120377] }.allSatisfy { $0.isSeason }
        #expect(seasons) // an ONA series' seasons
        let results = [Anime(id: "cyberpunk-edgerunners", title: "Cyberpunk: Edgerunners"),
                       Anime(id: "cyberpunk-edgerunners-2", title: "Cyberpunk: Edgerunners 2")]
        let hits = SeriesGrouping.group(results, index: index, query: "cyberpunk edgerunners")
        #expect(hits.map(\.face.id) == ["cyberpunk-edgerunners"])
        #expect(hits.first?.summary == "2 seasons")
    }

    @Test func seasonLabels() {
        #expect(SeriesGrouping.seasonLabel(Anime(id: "a", title: "The Eminence in Shadow 2nd Season"), show: nil) == "Season 2")
        #expect(SeriesGrouping.seasonLabel(Anime(id: "a", title: "Attack on Titan Season 3 Part 2"), show: nil) == "Season 3")
        #expect(SeriesGrouping.seasonLabel(Anime(id: "a", title: "Attack on Titan: The Final Season"), show: nil) == "Final Season")
        #expect(SeriesGrouping.seasonLabel(Anime(id: "a", title: "Lost Echoes"), show: Self.index.shows[2]) == "Movie")
        #expect(SeriesGrouping.seasonLabel(Anime(id: "a", title: "Frieren"), show: nil) == nil)
    }

    @Test func withoutAniListOnlyDubListingsFold() {
        let hits = SeriesGrouping.group(Self.results, index: nil, query: "eminence in shadow")
        #expect(hits.map(\.anime.id) == ["the-eminence-in-shadow-417", "the-eminence-in-shadow-season-2-553",
                                          "the-eminence-in-shadow-lost-echoes-691"])
        #expect(hits.first?.members.count == 2) // the first season and AnimeGG's dub
    }

    @Test func seriesAniListTellsApartStayApart() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 1, malID: 10, keys: ["fullmetal alchemist"], format: "TV", start: 20031004, series: 1),
            .init(anilistID: 2, malID: 20, keys: ["fullmetal alchemist season 2"], format: "TV", start: 20090405, series: 2),
        ])
        let results = [
            Anime(id: "a", title: "Fullmetal Alchemist"),
            Anime(id: "b", title: "Fullmetal Alchemist Season 2"),
            Anime(id: "c", title: "Fullmetal Alchemist (Dub)", source: .animegg),
        ]
        let hits = SeriesGrouping.group(results, index: index, query: "fullmetal")
        #expect(hits.map(\.anime.id) == ["a", "b"])
        #expect(hits.first?.members.map(\.id) == ["a", "c"])
    }

    /// AniList keeps One Piece's pilot apart from the series (an "alternative" version), but
    /// TheTVDB files both under one series: one card.
    @Test func theTVDBsSeriesJoinsCards() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 21, malID: 21, keys: ["one piece"], format: "TV", start: 1999_10_20, series: 21),
            .init(anilistID: 2386, malID: 2386, keys: ["one piece romance dawn story"], format: "SPECIAL", start: 2008_11_24, series: 2386),
            .init(anilistID: 9, malID: 9, keys: ["one punch man"], format: "TV", start: 2015_10_05, series: 9),
        ])
        let results = [Anime(id: "a", title: "One Piece"), Anime(id: "b", title: "One Piece: Romance Dawn Story"),
                       Anime(id: "c", title: "One Punch Man")]
        let tvdb = ["one piece": 81797, "one piece romance dawn story": 81797, "one punch man": 293088]
        #expect(SeriesGrouping.group(results, index: index, query: "one p").count == 3) // AniList alone: apart
        let hits = SeriesGrouping.group(results, index: index, query: "one p", tvdb: { tvdb[Anime.matchKey($0.title)] })
        #expect(hits.map(\.anime.id) == ["a", "c"])
        #expect(hits.first?.members.map(\.id) == ["a", "b"])
    }

    /// A card's called by the series' name, without a site's "(TV)", unless a season was asked for.
    @Test func cardsAreTitledAsTheSeries() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 1, malID: 40748, keys: ["jujutsu kaisen"], format: "TV", start: 2020_10_03, series: 1),
            .init(anilistID: 2, malID: 51009, keys: ["jujutsu kaisen season 2"], format: "TV", start: 2023_07_06, series: 1),
        ])
        let results = [Anime(id: "a", title: "Jujutsu Kaisen (TV)"), Anime(id: "b", title: "Jujutsu Kaisen Season 2")]
        #expect(SeriesGrouping.group(results, index: index, query: "jujutsu kaisen").first?.title == "Jujutsu Kaisen")
        #expect(SeriesGrouping.group([results[0]], index: index, query: "jujutsu").first?.title == "Jujutsu Kaisen")
        #expect(SeriesGrouping.group(results, index: index, query: "jujutsu kaisen season 2").first?.title == "Jujutsu Kaisen Season 2")
        #expect(SeriesHit.namesASeason("frieren 2nd season"))
        #expect(SeriesHit.namesASeason("jujutsu kaisen 0 movie"))
        #expect(!SeriesHit.namesASeason("one piece"))
    }

    @Test func eachSeriesKeepsItsBestPlace() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 1, malID: nil, keys: ["show a"], format: "TV", start: 2020_01_01, series: 1),
            .init(anilistID: 2, malID: nil, keys: ["show a season 2"], format: "TV", start: 2021_01_01, series: 1),
            .init(anilistID: 3, malID: nil, keys: ["show b"], format: "TV", start: 2020_01_01, series: 3),
        ])
        let results = [Anime(id: "a2", title: "Show A Season 2"), Anime(id: "b", title: "Show B"), Anime(id: "a", title: "Show A")]
        let hits = SeriesGrouping.group(results, index: index, query: "show")
        #expect(hits.map(\.anime.id) == ["a", "b"]) // series A where its season 2 was, opening its first season
    }

    /// HiAnime's "Jujutsu Kaisen (TV)" is AniList's "Jujutsu Kaisen"; AnimeHeaven lists it by
    /// its English name only; and "Jujutsu Kaisen 0 Movie" is AniList's movie "Jujutsu Kaisen 0".
    @Test func markersAndOtherNamesStillMatch() {
        let index = SeriesIndex(shows: [
            .init(anilistID: 1, malID: 40748, keys: ["jujutsu kaisen", "sorcery fight"], format: "TV", start: 2020_10_03, series: 1),
            .init(anilistID: 2, malID: 51009, keys: ["jujutsu kaisen season 2"], format: "TV", start: 2023_07_06, series: 1),
            .init(anilistID: 3, malID: 48561, keys: ["jujutsu kaisen 0"], format: "MOVIE", start: 2021_12_24, series: 1),
        ])
        let results = [
            Anime(id: "s2", title: "Jujutsu Kaisen 2nd Season"),
            Anime(id: "tv", title: "Jujutsu Kaisen (TV)"),
            Anime(id: "movie", title: "Jujutsu Kaisen 0 Movie"),
            Anime(id: "animeheaven:sf", title: "Sorcery Fight", source: .animeheaven),
        ]
        let hits = SeriesGrouping.group(results, index: index, query: "jujutsu kaisen")
        #expect(hits.map(\.anime.id) == ["tv"]) // the first season, by the title that names it
        #expect(hits.first?.members.count == 4)
        #expect(hits.first?.summary == "2 seasons · Movie")
    }

    @Test func seriesKeys() {
        let cases: [(String, String)] = [
            ("The Eminence in Shadow Season 2", "the eminence in shadow"),
            ("Kage no Jitsuryokusha ni Naritakute! 2nd Season", "kage no jitsuryokusha ni naritakute"),
            ("Attack on Titan: The Final Season Part 2", "attack on titan"),
            ("Mob Psycho 100 II", "mob psycho 100"),
            ("Mob Psycho 100", "mob psycho 100"),
            ("Jujutsu Kaisen 0: The Movie", "jujutsu kaisen 0"),
            ("Kaguya-sama (Dub)", "kaguya sama"),
            ("86", "86"),
            ("Season 2", "season 2"),
            ("Attack on Titan 3rd Season: Part II", "attack on titan"),
            ("Attack on Titan The Final Season: Part II", "attack on titan"),
            ("Mobile Suit Gundam 00: Second Season", "mobile suit gundam 00"),
            ("Jujutsu Kaisen (TV)", "jujutsu kaisen"),
        ]
        for (title, key) in cases {
            #expect(SeriesGrouping.seriesKey(Anime.matchKey(title)) == key, "\(title)")
        }
        #expect(SeriesGrouping.seriesKey(Anime.matchKey("Show Season 2 (Dub)"), seasons: false) == "show season 2")
    }
}
