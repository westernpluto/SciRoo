import Foundation
import Testing
@testable import SciRoo

@Suite("Schedule")
struct AnimeScheduleTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    static func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func seasons() {
        #expect(AnimeSchedule.Season.of(Self.date("2026-12-09T12:00:00Z"), calendar: Self.utc) == (.fall, 2026))
        #expect(AnimeSchedule.Season.of(Self.date("2027-02-01T12:00:00Z"), calendar: Self.utc) == (.winter, 2027))
        #expect(AnimeSchedule.Season.fall.moved(by: 1, year: 2026) == (.winter, 2027))
        #expect(AnimeSchedule.Season.winter.moved(by: -1, year: 2027) == (.fall, 2026))
        #expect(AnimeSchedule.Season.spring.moved(by: -8, year: 2026) == (.spring, 2024))
        #expect(AnimeSchedule.Season.summer.label == "Summer")
    }

    /// AniList's answer (2026-12-09), trimmed.
    static let answer = Data(#"""
    {"data":{"Page":{"pageInfo":{"hasNextPage":true},"media":[
     {"id":21,"idMal":21,"format":"TV","episodes":null,"status":"RELEASING","title":{"english":"ONE PIECE","romaji":"ONE PIECE"},"synonyms":["OP"],
      "coverImage":{"extraLarge":"https://img/21.jpg"},"studios":{"nodes":[{"name":"Toei Animation"}]},"startDate":{"year":1999,"month":10},
      "nextAiringEpisode":{"airingAt":1797516960,"episode":1181}},
     {"id":176301,"idMal":58514,"format":"TV","episodes":24,"status":"RELEASING","title":{"english":"The Apothecary Diaries Season 3","romaji":"Kusuriya no Hitorigoto 3rd Season"},"synonyms":[],
      "coverImage":{"large":"https://img/176301.jpg"},"studios":{"nodes":[]},"startDate":{"year":2026,"month":10},
      "nextAiringEpisode":{"airingAt":1797343200,"episode":11}},
     {"id":3,"idMal":null,"format":"MOVIE","episodes":1,"status":"NOT_YET_RELEASED","title":{"english":null,"romaji":"Kono Eiga"},"synonyms":[],
      "coverImage":null,"studios":null,"startDate":{"year":2027},"nextAiringEpisode":null}]}}}
    """#.utf8)

    @Test func readsListings() throws {
        let page = try #require(AnimeSchedule.parse(Self.answer))
        #expect(page.hasMore)
        #expect(page.listings.map(\.title) == ["ONE PIECE", "The Apothecary Diaries Season 3", "Kono Eiga"])
        let piece = page.listings[0]
        #expect(piece.malID == 21 && piece.nextEpisode == 1181 && piece.studio == "Toei Animation")
        #expect(piece.nextAiring == Date(timeIntervalSince1970: 1797516960))
        #expect(piece.altTitles == ["OP"]) // the romaji is the title itself
        #expect(page.listings[1].cover?.lastPathComponent == "176301.jpg")
        #expect(page.listings[1].formatCaption == "TV · 24 eps")
        #expect(page.listings[2].formatCaption == "Movie · Upcoming")
        #expect(page.listings[2].entry.malID == nil)
        #expect(AnimeSchedule.parse(Data("{}".utf8)) == nil)
    }

    /// The week from today: each show under the weekday it airs, in time order.
    @Test func aWeekFromToday() throws {
        func show(_ id: Int, _ title: String, _ airing: String) -> AnimeSchedule.Listing {
            AnimeSchedule.Listing(anilistID: id, title: title, nextAiring: Self.date(airing))
        }
        let shows = [show(1, "Sunday Late", "2026-12-13T15:00:00Z"), show(2, "Wednesday", "2026-12-16T10:00:00Z"),
                     show(3, "Sunday Early", "2026-12-13T09:00:00Z"), show(4, "Today, later", "2026-12-09T20:00:00Z"),
                     AnimeSchedule.Listing(anilistID: 5, title: "No date"),
                     show(6, "On a break", "2027-01-03T09:00:00Z")] // back in January: not this week's
        let week = AnimeSchedule.week(shows, now: Self.date("2026-12-09T12:00:00Z"), calendar: Self.utc) // a Wednesday
        #expect(week.count == 7)
        #expect(week.map(\.name).prefix(3) == ["Today", "Tomorrow", "Friday"])
        #expect(week[0].listings.map(\.title) == ["Wednesday", "Today, later"]) // both on Wednesdays, by time of day
        #expect(week[4].name == "Sunday")
        #expect(week[4].listings.map(\.title) == ["Sunday Early", "Sunday Late"])
        #expect(week.flatMap(\.listings).count == 4) // no date, no day; a break, not this week
    }

    /// Just after midnight, a show on at nine tonight hasn't aired, though it's over 20 hours off.
    @Test func tonightsEpisodeHasNotAiredYet() {
        func show(_ airing: String) -> AnimeSchedule.Listing {
            AnimeSchedule.Listing(anilistID: 1, title: "Tonight", nextAiring: Self.date(airing))
        }
        let now = Self.date("2026-12-31T00:18:00Z")
        #expect(!AnimeSchedule.hasAired(show("2026-12-31T21:00:00Z"), now: now, calendar: Self.utc))
        #expect(!AnimeSchedule.hasAired(show("2026-12-31T00:10:00Z"), now: now, calendar: Self.utc)) // on now
        #expect(AnimeSchedule.hasAired(show("2027-01-07T00:05:00Z"), now: now, calendar: Self.utc)) // the next is a week off
    }

    /// What's on next, how long until it, and when that is in words.
    @Test func whatsNext() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Denver"))
        calendar.locale = Locale(identifier: "en_US")
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 21, minute: 15)))
        func show(_ id: Int, in minutes: Double?) -> AnimeSchedule.Listing {
            AnimeSchedule.Listing(anilistID: id, title: "\(id)", nextAiring: minutes.map { now.addingTimeInterval($0 * 60) })
        }
        let shows = [show(1, in: 400), show(2, in: 90), show(3, in: -5), show(4, in: nil), show(5, in: 90)]
        #expect(AnimeSchedule.next(shows, after: now)?.anilistID == 2) // the first of the two at that time
        #expect(AnimeSchedule.next([show(3, in: -5), show(4, in: nil)], after: now) == nil)

        func countdown(_ minutes: Double) -> String { AnimeSchedule.countdown(to: now.addingTimeInterval(minutes * 60), now: now) }
        #expect(countdown(-3) == "Now")
        #expect(countdown(24.2) == "in 25 min")
        #expect(countdown(60) == "in 1 h")
        #expect(countdown(200) == "in 3 h 20 min")
        #expect(countdown(1500) == "in 1 day")
        #expect(countdown(3 * 1440 + 5) == "in 3 days")

        #expect(AnimeSchedule.when(now.addingTimeInterval(30 * 60), now: now, calendar: calendar).hasPrefix("Today at "))
        #expect(AnimeSchedule.when(now.addingTimeInterval(4 * 3600), now: now, calendar: calendar).hasPrefix("Tomorrow at "))
        #expect(AnimeSchedule.when(now.addingTimeInterval(40 * 3600), now: now, calendar: calendar).hasPrefix("Saturday at "))
    }
}
