import Foundation
import Testing
@testable import SciRoo

@Suite("Show info and seasons")
struct ShowInfoTests {
    /// AniList's answer for Attack on Titan (2026-12-09), trimmed.
    static let detail = Data(#"""
    {"data":{"media":{"id":16498,"idMal":16498,"type":"ANIME","format":"TV","status":"FINISHED","episodes":25,
     "season":"SPRING","seasonYear":2013,"duration":24,"averageScore":85,"genres":["Action","Drama"],
     "description":"Several hundred years ago, humans were nearly exterminated by <i>titans</i>.<br><br>\n(Source: Crunchyroll)",
     "bannerImage":"https://s4.anilist.co/banner.jpg","title":{"english":"Attack on Titan","romaji":"Shingeki no Kyojin"},
     "synonyms":["AoT"],"startDate":{"year":2013,"month":4},"studios":{"nodes":[{"name":"WIT STUDIO"}]},
     "coverImage":{"extraLarge":"https://s4.anilist.co/xl.jpg","large":"https://s4.anilist.co/l.jpg","color":"#e4a15d"},
     "relations":{"edges":[{"relationType":"SEQUEL","node":{"id":20958,"type":"ANIME"}},
                           {"relationType":"PREQUEL","node":{"id":20811,"type":"ANIME"}},
                           {"relationType":"ADAPTATION","node":{"id":53390,"type":"MANGA"}},
                           {"relationType":"SIDE_STORY","node":{"id":18397,"type":"ANIME"}}]}}}}
    """#.utf8)

    @Test func readsTheShow() throws {
        let info = try #require(ShowInfoProvider.parseInfo(Self.detail, malID: 16498))
        #expect(info.title == "Attack on Titan")
        #expect(info.score == 85)
        #expect(info.formatLabel == "TV")
        #expect(info.statusLabel == "Finished")
        #expect(info.seasonLabel == "Spring 2013")
        #expect(info.studios == ["WIT STUDIO"])
        #expect(info.genres == ["Action", "Drama"])
        #expect(info.synopsis == "Several hundred years ago, humans were nearly exterminated by titans.")
        #expect(info.banner?.host() == "s4.anilist.co")
        #expect(info.color == "#e4a15d")
    }

    @Test func followsOnlySequelsAndPrequels() throws {
        let media = try #require(ShowInfoProvider.mediaObjects(in: Self.detail).first)
        #expect(ShowInfoProvider.chainNeighbours(of: media) == [20958, 20811]) // not the manga, not the side story
    }

    @Test func ordersTheFranchiseOldestFirst() {
        func entry(_ id: Int, _ year: Int?, _ month: Int?, _ format: String = "TV") -> ShowInfo.Entry {
            ShowInfo.Entry(anilistID: id, title: "\(id)", format: format, year: year, month: month)
        }
        let ordered = ShowInfoProvider.order([entry(3, 2019, 4), entry(1, 2013, 4), entry(9, nil, nil), entry(2, 2017, 4, "MOVIE")])
        #expect(ordered.map(\.anilistID) == [1, 2, 3, 9])
        #expect(ordered.filter(\.isSeason).map(\.anilistID) == [1, 3, 9])
    }

    @Test func cleansSynopses() {
        let raw = "Line one<br>\n<b>Bold</b> &amp; more.<br><br><br><br>Last.\n\n(Source: MAL Rewrite)\nNote: aired early."
        #expect(ShowInfoProvider.cleanSynopsis(raw) == "Line one\nBold & more.\n\nLast.")
    }

    @Test func readsBatchedEntries() throws {
        let batch = Data(#"""
        {"data":{"m1":{"id":2,"idMal":25777,"format":"TV","title":{"english":null,"romaji":"Shingeki no Kyojin Season 2"},
          "synonyms":["Attack on Titan 2"],"startDate":{"year":2017,"month":4},"episodes":12,"coverImage":{"large":"https://x/2.jpg"}},
         "m0":{"id":1,"idMal":16498,"format":"TV","title":{"english":"Attack on Titan","romaji":"Shingeki no Kyojin"},"startDate":{"year":2013,"month":4}}}}
        """#.utf8)
        let entries = ShowInfoProvider.mediaObjects(in: batch).compactMap(ShowInfoProvider.entry)
        #expect(entries.map(\.anilistID) == [1, 2]) // m0, m1
        #expect(entries[1].title == "Shingeki no Kyojin Season 2")
        #expect(entries[1].altTitles == ["Attack on Titan 2"])
        #expect(entries[1].malID == 25777)
        #expect(entries[1].episodes == 12)
    }
}
