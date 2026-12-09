import Foundation
import Testing
@testable import SciRoo

@Suite("Browsing: one entry per series")
struct SeriesFoldingTests {
    @Test func seriesNames() {
        let cases: [(String, String)] = [
            ("Frieren: Beyond Journey's End Season 2", "Frieren: Beyond Journey's End"),
            ("Attack on Titan: The Final Season Part 2", "Attack on Titan"),
            ("Attack on Titan Season 3 Part 2", "Attack on Titan"),
            ("The Eminence in Shadow 2nd Season", "The Eminence in Shadow"),
            ("Re:ZERO -Starting Life in Another World- Season 4", "Re:ZERO -Starting Life in Another World-"),
            ("Jujutsu Kaisen (TV)", "Jujutsu Kaisen"),
            ("Mob Psycho 100 II", "Mob Psycho 100"),
            ("My Hero Academia Final Season", "My Hero Academia"),
            ("Sakamoto Days Part 2", "Sakamoto Days"),
            ("Kaiju No. 8", "Kaiju No. 8"),        // its number is its name
            ("86", "86"),
            ("Season 2", "Season 2"),               // never to nothing
            ("Mobile Suit Gundam 00: Second Season", "Mobile Suit Gundam 00"),
        ]
        for (title, name) in cases { #expect(SeriesFolding.seriesTitle(title) == name, "\(title)") }
    }

    static func item(_ id: String, _ title: String, rank: Int? = nil) -> BrowseItem {
        BrowseItem(anime: Anime(id: id, title: title), rank: rank)
    }

    /// Trending, say: a series' seasons are one entry, where its first was, named for the series.
    @Test func aSeriesOncePerList() {
        let items = [Self.item("frieren-2", "Frieren: Beyond Journey's End Season 2", rank: 1),
                     Self.item("dandadan", "Dan Da Dan", rank: 2),
                     Self.item("frieren", "Frieren: Beyond Journey's End", rank: 3),
                     Self.item("titan-4", "Attack on Titan: The Final Season Part 2", rank: 4)]
        let folded = SeriesFolding.fold(items) { "title:" + SeriesGrouping.seriesKey(Anime.matchKey($0.title)) }
        #expect(folded.map(\.anime.id) == ["frieren-2", "dandadan", "titan-4"])
        #expect(folded[0].seriesTitle == "Frieren: Beyond Journey's End") // the plain entry's name
        #expect(folded[1].seriesTitle == nil)                              // already the series' name
        #expect(folded[2].seriesTitle == "Attack on Titan")
    }

    /// TheTVDB's series ties entries the titles don't (an arc's name), and the entry opens the
    /// season you've been watching.
    @Test func theSeriesDecidesAndWatchedOpens() {
        let items = [Self.item("swordsmith", "Demon Slayer: Kimetsu no Yaiba Swordsmith Village Arc"),
                     Self.item("demon-slayer", "Demon Slayer: Kimetsu no Yaiba")]
        let tvdb = ["swordsmith": 348545, "demon-slayer": 348545]
        let watched = Anime(id: "demon-slayer", title: "Demon Slayer: Kimetsu no Yaiba")
        let folded = SeriesFolding.fold(items, series: { "tvdb:\(tvdb[$0.id] ?? 0)" }) { _, _ in watched }
        #expect(folded.count == 1)
        #expect(folded.first?.anime.id == "demon-slayer")
        #expect(folded.first?.seriesTitle == "Demon Slayer: Kimetsu no Yaiba")
    }
}
