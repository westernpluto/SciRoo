import Foundation
import Testing
@testable import SciRoo

@Suite("Episode guide")
struct EpisodeGuideTests {
    /// The shape of ani.zip's answer (2026-12-09), trimmed: regular episodes "1"…, specials "S1"….
    static let response = Data(#"""
    {"titles":{"en":"Frieren: Beyond Journey's End"},"episodes":{
     "1":{"episode":"1","episodeNumber":1,"title":{"ja":"冒険の終わり","en":"The Journey's End","x-jat":"Bouken no Owari"},"airDate":"2023-09-29","image":"https://artworks.thetvdb.com/a.jpg","runtime":24},
     "3":{"episode":"3","episodeNumber":3,"title":{"en":"Killing Magic"},"airDate":"2023-09-29","summary":"Frieren`s old foe returns.\nSource: Crunchyroll"},
     "2":{"episode":"2","episodeNumber":2,"title":{"en":"","x-jat":"Souryo no Uso"},"airdate":"2023-09-29T00:00:00Z"},
     "29":{"episode":"29","episodeNumber":29,"title":{"en":"Not Yet"},"airDate":"2099-01-01"},
     "30":{"episode":"30","episodeNumber":30},
     "S1":{"episode":"S1","episodeNumber":1,"title":{"en":"A Special"},"airDate":"2024-01-01"}},
     "mappings":{"mal_id":52991,"anilist_id":154587}}
    """#.utf8)

    @Test func readsRegularEpisodesInOrder() throws {
        let guide = try #require(EpisodeGuide.parse(Self.response, malID: 52991))
        #expect(guide.entries.map(\.number) == [1, 2, 3, 29, 30]) // specials skipped
        #expect(guide.entries[0].title == "The Journey's End")
        #expect(guide.entries[1].title == "Souryo no Uso") // empty English title: the romaji one
        #expect(guide.entries[1].airDate == "2023-09-29")
        #expect(guide.entries[0].image?.host() == "artworks.thetvdb.com")
        #expect(guide.anilistID == 154587)
        #expect(guide.aired(by: "2026-12-09").count == 3)
        #expect(guide.upcoming(after: "2026-12-09")?.number == 29)
        #expect(EpisodeGuide.parse(Data("{}".utf8), malID: 1) == nil)
        #expect(EpisodeGuide.parse(Data("nope".utf8), malID: 1) == nil)
    }

    @Test func backtickApostrophesAreSmoothed() throws {
        let guide = try #require(EpisodeGuide.parse(Self.response, malID: 52991))
        #expect(guide.entries[2].overview == "Frieren\u{2019}s old foe returns.") // and its "Source:" line dropped
        #expect(EpisodeGuide.tidied("I`m Luffy! The Man Who`s Gonna Be King") == "I\u{2019}m Luffy! The Man Who\u{2019}s Gonna Be King")
        #expect(EpisodeGuide.tidied("The Journey's End") == "The Journey's End")
    }

    static func guide(_ numbers: ClosedRange<Int>, upcoming: Int? = nil) -> EpisodeGuide.Guide {
        var entries = numbers.map { EpisodeGuide.Entry(number: $0, title: "Title \($0)", airDate: "2020-01-01", image: nil) }
        if let upcoming { entries.append(.init(number: upcoming, title: "Soon", airDate: "2099-01-01", image: nil)) }
        return EpisodeGuide.Guide(malID: 21, entries: entries)
    }

    @Test func everyAiredEpisodeIsListed() throws {
        // AnimeHeaven's One Piece: 1–130 and 1033–1180, with a few half episodes
        let heaven = (Array(1...130) + Array(1033...1180)).map { Episode(id: "k\($0)", number: String($0), source: .animeheaven) }
            + [Episode(id: "k1073.5", number: "1073.5", source: .animeheaven)]
        let combined = try #require(EpisodeGuide.combine(heaven, with: Self.guide(1...1180, upcoming: 1181),
                                                         today: "2026-12-09", guideOnlySource: .animeheaven))
        #expect(combined.count == 1181) // 1180 aired + the half episode; 1181 hasn't aired
        #expect(Catalog.missingNumbers(in: combined).isEmpty)
        let gap = combined.filter(\.isGuideOnly).compactMap(\.integerNumber)
        #expect(gap.first == 131)
        #expect(gap.last == 1032)
        #expect(combined.first?.id == "k1")
        #expect(combined.first?.title == "Title 1")
        #expect(combined.contains { $0.number == "1073.5" })
        #expect(combined.allSatisfy { $0.source == .animeheaven })
        // every episode has its own identity: lists are drawn by it (sharing one drew blanks)
        #expect(Set(combined.map(\.id)).count == combined.count)
        #expect(Set(combined.map(\.listID)).count == combined.count)
        #expect(combined.first { $0.integerNumber == 500 }?.id == "guide:500")
    }

    @Test func undatedPlaceholdersAreNotOut() {
        func entry(_ number: Int, _ date: String?) -> EpisodeGuide.Entry { .init(number: number, title: nil, airDate: date, image: nil) }
        // One Piece in December 2026: 1180 aired, 1181–1184 listed without dates
        let placeholders = EpisodeGuide.Guide(malID: 21, entries: [entry(1179, "2026-09-20"), entry(1180, "2026-09-27"),
                                                                   entry(1181, nil), entry(1184, nil)])
        #expect(placeholders.aired(by: "2026-12-09").map(\.number) == [1179, 1180])
        #expect(placeholders.upcoming(after: "2026-12-09") == nil)
        // an undated episode between aired ones is out
        let sparse = EpisodeGuide.Guide(malID: 1, entries: [entry(1, "1999-10-20"), entry(2, nil), entry(3, "1999-11-03")])
        #expect(sparse.aired(by: "2026-12-09").count == 3)
        // no dates at all: all out
        let undated = EpisodeGuide.Guide(malID: 1, entries: [entry(1, nil), entry(2, nil)])
        #expect(undated.aired(by: "2026-12-09").count == 2)
    }

    @Test func aSourceAheadOfTheGuideKeepsItsEpisode() throws {
        let source = (1...13).map { Episode(id: "\($0)", number: String($0)) }
        let combined = try #require(EpisodeGuide.combine(source, with: Self.guide(1...12), today: "2026-12-09",
                                                         guideOnlySource: .hianime))
        #expect(combined.count == 13)
        #expect(combined.last?.title == nil)
    }

    @Test func aGuideForAnotherShowIsIgnored() {
        // the source has 1,180 episodes, the guide 12: the MAL id can't be this show's
        let source = (1...1180).map { Episode(id: "\($0)", number: String($0)) }
        #expect(EpisodeGuide.combine(source, with: Self.guide(1...12), today: "2026-12-09", guideOnlySource: .hianime) == nil)
    }

    @Test func guideOnlyEpisodesPlayByNumber() {
        let show = Anime(id: "animeheaven:1ht8d", title: "One Piece", source: .animeheaven, path: "1ht8d", malID: 21)
        let missing = Episode.guideOnly(number: 500, source: .animeheaven)
        // AnimeHeaven doesn't list it, so it isn't asked: the MAL player first
        let steps = Catalog.streamPlan(for: missing, of: show, mode: .sub).map(\.name)
        #expect(steps.first == "MAL player")
        #expect(!steps.contains("AnimeHeaven"))
        // Miruro plays any episode by number, so it is asked
        let miruroShow = Anime(id: "154587", title: "Frieren", source: .miruro, path: "154587", malID: 52991)
        let miruroEpisode = Episode.guideOnly(number: 5, source: .miruro)
        #expect(Catalog.streamPlan(for: miruroEpisode, of: miruroShow, mode: .sub).first?.name == "Miruro")
    }
}
