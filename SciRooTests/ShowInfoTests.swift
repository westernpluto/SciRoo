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

    @Test func aShowNotOutYetHasNothingToPlay() {
        // The Eminence in Shadow: Lost Echoes, as AniList had it on 2026-12-09
        var movie = ShowInfo(malID: 57584, anilistID: 171952, title: "The Eminence in Shadow: Lost Echoes",
                             format: "MOVIE", episodes: 1, status: "NOT_YET_RELEASED", startYear: 2027, startMonth: 5)
        #expect(movie.isUnreleased(today: "2026-12-09"))
        #expect(movie.isUnreleased(today: "2027-05-20")) // "May 2027": could still be later in May
        #expect(!movie.isUnreleased(today: "2027-06-01")) // AniList behind: trust the date
        movie.startDay = 14
        #expect(!movie.isUnreleased(today: "2027-05-14"))
        movie.startYear = nil
        #expect(movie.isUnreleased(today: "2027-05-14")) // no date at all: AniList's word
        #expect(movie.premiereLabel == "Not out yet")
        movie.status = "FINISHED"
        #expect(!movie.isUnreleased(today: "2000-01-01"))
        let year = ShowInfo(malID: 1, anilistID: 1, title: "", status: "NOT_YET_RELEASED", startYear: 2028)
        #expect(year.premiereLabel == "Premieres 2028")
    }

    @Test func runtimes() {
        func runtime(_ minutes: Int?) -> String? { ShowInfo(malID: 1, anilistID: 1, title: "", duration: minutes).runtimeLabel }
        #expect(runtime(107) == "1 h 47 min")
        #expect(runtime(120) == "2 h")
        #expect(runtime(24) == "24 min")
        #expect(runtime(nil) == nil)
        #expect(runtime(0) == nil)
    }

    @Test func readsTheStartDate() throws {
        let info = try #require(ShowInfoProvider.parseInfo(Self.detail, malID: 16498))
        #expect(info.startYear == 2013)
        #expect(info.startMonth == 4)
        #expect(info.startDay == nil)
    }

    /// After "too many requests", AniList isn't asked again until its window resets.
    @Test func aRateLimitHoldsRequests() {
        let gate = AniListGate()
        #expect(gate.blockedUntil < .now)
        gate.block(for: 30)
        #expect(gate.blockedUntil.timeIntervalSinceNow > 25)
        gate.block(for: 5) // never shortened
        #expect(gate.blockedUntil.timeIntervalSinceNow > 25)
        gate.block(for: 10_000) // capped
        #expect(gate.blockedUntil.timeIntervalSinceNow <= 120)
        // the minute's last few requests are kept for show pages
        #expect(!gate.reserveReached)
        gate.record(remaining: 20)
        #expect(!gate.reserveReached)
        gate.record(remaining: AniListGate.reserve)
        #expect(gate.reserveReached)
    }

    /// A show page asks AniList again only while it's holding requests back: otherwise, at once,
    /// nothing (no request).
    @Test func askingAgainOnlyWhileAniListHoldsBack() async {
        guard AniListGate.shared.blockedUntil < .now else { return } // a live suite's block: not this test's case
        let started = Date.now
        #expect(await Catalog.showInfoOnceAniListAllows(for: Anime(id: "x", title: "X")) == nil)
        #expect(Date.now.timeIntervalSince(started) < 1)
    }

    /// One Piece's movies and specials hang off it as side stories and recaps; crossovers
    /// (CHARACTER) and other adaptations (ALTERNATIVE) aren't part of it.
    @Test func whatHangsOffASeries() throws {
        let media = try #require(try JSONSerialization.jsonObject(with: Data(#"""
        {"id":21,"relations":{"edges":[
         {"relationType":"SIDE_STORY","node":{"id":12859,"type":"ANIME"}},
         {"relationType":"SUMMARY","node":{"id":15323,"type":"ANIME"}},
         {"relationType":"CHARACTER","node":{"id":813,"type":"ANIME"}},
         {"relationType":"ALTERNATIVE","node":{"id":1094,"type":"ANIME"}},
         {"relationType":"ADAPTATION","node":{"id":30013,"type":"MANGA"}},
         {"relationType":"PREQUEL","node":{"id":167404,"type":"ANIME"}}]}}
        """#.utf8)) as? [String: Any])
        #expect(ShowInfoProvider.neighbours(of: media, types: ShowInfoProvider.attachedRelations) == [12859, 15323])
        #expect(ShowInfoProvider.neighbours(of: media, types: ShowInfoProvider.franchiseRelations) == [12859, 15323, 167404])
        #expect(ShowInfoProvider.chainNeighbours(of: media) == [167404])
    }

    /// (a movie with a stray beside it is a movie; a movie in parts, or a series with a prologue, keeps them all)
    @Test func aMoviesStrayEpisode() {
        func numbers(_ list: [String], _ format: String?, _ count: Int?) -> [String] {
            ShowInfo.withoutStrays(list.map { Episode(id: $0, number: $0) }, format: format, count: count).map(\.number)
        }
        #expect(numbers(["0", "1"], "MOVIE", 1) == ["1"])
        #expect(numbers(["0", "1"], "MOVIE", nil) == ["1"])
        #expect(numbers(["1", "2"], "MOVIE", 1) == ["1", "2"])
        #expect(numbers(["0"], "MOVIE", 1) == ["0"])
        #expect(numbers(["0", "1", "2"], "TV", 12) == ["0", "1", "2"])
        #expect(numbers(["0", "1"], nil, nil) == ["0", "1"])
    }

    @Test func moviesAndSpecialsApart() {
        var info = ShowInfo(malID: 21, anilistID: 21, title: "One Piece")
        info.related = [ShowInfo.Entry(anilistID: 1, title: "Film: Red", format: "MOVIE"),
                        ShowInfo.Entry(anilistID: 2, title: "Episode of Nami", format: "SPECIAL"),
                        ShowInfo.Entry(anilistID: 3, title: "Strong World Episode 0", format: "OVA")]
        #expect(info.movies.map(\.anilistID) == [1])
        #expect(info.specials.map(\.anilistID) == [2, 3])
    }
}
