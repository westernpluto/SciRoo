import Foundation
import Testing
@testable import SciRoo

@Suite("MAL id lookup")
struct MALLookupTests {
    /// AniList's answer to "Frieren: Beyond Journey's End" (2026-12-07): mini-anime come first.
    static let response = Data(#"""
{"data":{"Page":{"media":[{"idMal":null,"title":{"romaji":"Sousou no Frieren: \u25cf\u25cf no Mahou Part 2","english":null,"native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \uff5e\u25cf\u25cf\u306e\u9b54\u6cd5\uff5e 2\u30af\u30fc\u30eb"},"synonyms":["Sousou no Frieren Mini Anime","Frieren: Beyond Journey\u2019s End Mini Anime","Sousou no Frieren: Marumaru no Mahou","\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u30df\u30cb\u30a2\u30cb\u30e1","Frieren: Beyond Journey's End: Magic of ??"]},{"idMal":56885,"title":{"romaji":"Sousou no Frieren: \u25cf\u25cf no Mahou","english":null,"native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \uff5e\u25cf\u25cf\u306e\u9b54\u6cd5\uff5e"},"synonyms":["Sousou no Frieren Mini Anime","Frieren: Beyond Journey\u2019s End Mini Anime","\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u30df\u30cb\u30a2\u30cb\u30e1","Sousou no Frieren Marumaru no Mahou","\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u30df\u30cb\u30a2\u30cb\u30e1","Frieren: Beyond Journey's End: Magic of ??"]},{"idMal":52991,"title":{"romaji":"Sousou no Frieren","english":"Frieren: Beyond Journey\u2019s End","native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3"},"synonyms":["Frieren at the Funeral","\uc7a5\uc1a1\uc758 \ud504\ub9ac\ub80c","Frieren - Oltre la Fine del Viaggio","\u0e04\u0e33\u0e2d\u0e18\u0e34\u0e29\u0e10\u0e32\u0e19\u0e43\u0e19\u0e27\u0e31\u0e19\u0e17\u0e35\u0e48\u0e08\u0e32\u0e01\u0e25\u0e32 Frieren","Frieren e a Jornada para o Al\u00e9m","Frieren \u2013 Nach dem Ende der Reise","\u846c\u9001\u7684\u8299\u8389\u84ee","Frieren: M\u00e1s all\u00e1 del final del viaje","Frieren en el funeral","S\u014ds\u014d no Fur\u012bren","Frieren. U kresu drogi","Frieren - Ph\u00e1p s\u01b0 ti\u1ec5n t\u00e1ng","\u0424\u0440\u0438\u0440\u0435\u043d, \u043f\u0440\u043e\u0432\u043e\u0436\u0430\u044e\u0449\u0430\u044f \u0432 \u043f\u043e\u0441\u043b\u0435\u0434\u043d\u0438\u0439 \u043f\u0443\u0442\u044c","\u0641\u0631\u064a\u0631\u0646: \u0645\u0627 \u0648\u0631\u0627\u0621 \u0646\u0647\u0627\u064a\u0629 \u0627\u0644\u0631\u062d\u0644\u0629","Frieren: Tras finalizar el viaje"]},{"idMal":59978,"title":{"romaji":"Sousou no Frieren 2nd Season","english":"Frieren: Beyond Journey\u2019s End Season 2","native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u7b2c2\u671f"},"synonyms":["\u041f\u0440\u043e\u0432\u043e\u0436\u0430\u044e\u0449\u0430\u044f \u0432 \u043f\u043e\u0441\u043b\u0435\u0434\u043d\u0438\u0439 \u043f\u0443\u0442\u044c \u0424\u0440\u0438\u0440\u0435\u043d 2","\uc7a5\uc1a1\uc758 \ud504\ub9ac\ub80c 2\uae30"]},{"idMal":null,"title":{"romaji":"Sousou no Frieren: \u25cf\u25cf no Mahou Part 3","english":null,"native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \uff5e\u25cf\u25cf\u306e\u9b54\u6cd5\uff5e 3\u30af\u30fc\u30eb"},"synonyms":["Sousou no Frieren 2nd Season Mini Anime","Frieren: Beyond Journey\u2019s End Season 2 Mini Anime","Sousou no Frieren: Marumaru no Mahou"]},{"idMal":63816,"title":{"romaji":"Sousou no Frieren 3rd Season","english":null,"native":"\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u7b2c3\u671f"},"synonyms":["Frieren: Beyond Journey\u2019s End Season 3 Golden Land Arc","\u846c\u9001\u306e\u30d5\u30ea\u30fc\u30ec\u30f3 \u7b2c3\u671f\u3010\u9ec4\u91d1\u90f7\u7de8\u3011","Sousou no Frieren 3rd Season [Ougonkyou-hen]"]}]}}}
"""#.utf8)

    @Test func exactTitleOnlySkippingMiniAnime() {
        let show = Anime(id: "animeheaven:ak2gr", title: "Frieren: Beyond Journey's End", source: .animeheaven)
        #expect(MALLookup.match(in: Self.response, keys: show.matchKeys) == 52991)
    }

    @Test func romajiAndSeasonsMatchToo() {
        let season2 = Anime(id: "animegg:x", title: "Sousou no Frieren 2nd Season", source: .animegg)
        #expect(MALLookup.match(in: Self.response, keys: season2.matchKeys) == 59978)
        let romaji = Anime(id: "animegg:y", title: "Sousou no Frieren", source: .animegg)
        #expect(MALLookup.match(in: Self.response, keys: romaji.matchKeys) == 52991)
    }

    /// HiAnime's "Jujutsu Kaisen 0 Movie" is AniList's movie "Jujutsu Kaisen 0"; the word only
    /// gives way for a movie, never for the TV series whose name it shares.
    @Test func aMovieMatchesWithoutTheWord() {
        let answer = Data(#"""
        {"data":{"Page":{"media":[
         {"idMal":40748,"format":"TV","title":{"romaji":"Jujutsu Kaisen","english":"JUJUTSU KAISEN"},"synonyms":[]},
         {"idMal":48561,"format":"MOVIE","title":{"romaji":"Gekijouban Jujutsu Kaisen 0","english":"JUJUTSU KAISEN 0"},"synonyms":["Jujutsu Kaisen 0"]}]}}}
        """#.utf8)
        func keys(_ title: String) -> (Set<String>, Set<String>) {
            let keys = Anime(id: "x", title: title).matchKeys
            return (keys.union(keys.map { SeriesGrouping.seriesKey($0, seasons: false) }),
                    Set(keys.compactMap(SeriesGrouping.withoutMovieWord)))
        }
        let movie = keys("Jujutsu Kaisen 0 Movie")
        #expect(MALLookup.match(in: answer, keys: movie.0, movieKeys: movie.1) == 48561)
        let tv = keys("Jujutsu Kaisen (TV)")
        #expect(MALLookup.match(in: answer, keys: tv.0, movieKeys: tv.1) == 40748)
        let notAMovie = keys("Jujutsu Kaisen Movie") // "Jujutsu Kaisen" is the TV series: no
        #expect(MALLookup.match(in: answer, keys: notAMovie.0, movieKeys: notAMovie.1) == nil)
    }

    @Test func noExactMatchNoID() {
        let other = Anime(id: "z", title: "Frieren", source: .animegg)
        #expect(MALLookup.match(in: Self.response, keys: other.matchKeys) == nil)
        #expect(MALLookup.match(in: Data("nope".utf8), keys: other.matchKeys) == nil)
    }
}

@Suite("Stream store")
struct StreamStoreTests {
    nonisolated static func info(_ path: String) -> StreamInfo {
        StreamInfo(master: URL(string: "https://cdn.example/\(path).m3u8")!, variants: [], referer: "",
                   subtitles: [], malID: nil)
    }

    /// Counts how many times a stream was really resolved.
    actor Counter {
        var count = 0
        func next() -> Int { count += 1; return count }
    }

    @Test func keepsAndMarksCachedStreams() async throws {
        let store = StreamStore()
        let counter = Counter()
        let first = try await store.stream(key: "a", fresh: false) { let n = await counter.next(); return Self.info("a\(n)") }
        let second = try await store.stream(key: "a", fresh: false) { let n = await counter.next(); return Self.info("a\(n)") }
        #expect(first.master == second.master)
        #expect(!first.fromCache)
        #expect(second.fromCache)
        #expect(await counter.count == 1)

        // fresh skips what's kept
        let third = try await store.stream(key: "a", fresh: true) { let n = await counter.next(); return Self.info("a\(n)") }
        #expect(third.master.lastPathComponent == "a2.m3u8")
        #expect(!third.fromCache)
    }

    @Test func sharesARequestInFlight() async throws {
        let store = StreamStore()
        let counter = Counter()
        let slow: @Sendable () async throws -> StreamInfo = {
            let n = await counter.next()
            try await Task.sleep(for: .milliseconds(200))
            return Self.info("b\(n)")
        }
        async let one = store.stream(key: "b", fresh: false, resolve: slow)
        async let two = store.stream(key: "b", fresh: false, resolve: slow)
        let (x, y) = try await (one, two)
        #expect(x.master == y.master)
        #expect(await counter.count == 1)
    }

    @Test func failuresAreNotKept() async throws {
        let store = StreamStore()
        await #expect(throws: ProviderError.self) {
            try await store.stream(key: "c", fresh: false) { throw ProviderError.noSources(.sub) }
        }
        let ok = try await store.stream(key: "c", fresh: false) { Self.info("c") }
        #expect(!ok.fromCache)
    }
}

@Suite("Switching source")
@MainActor
struct SourceSwitchTests {
    @Test func streamsAreKeptPerSource() {
        let show = Anime(id: "frieren-481", title: "Frieren")
        let onHiAnime = Catalog.streamKey(Episode(id: "9227", number: "1", source: .hianime), show, .sub)
        let onAnimeGG = Catalog.streamKey(Episode(id: "x-episode-1", number: "1", source: .animegg), show, .sub)
        // a switch must never get the other source's kept stream back
        #expect(onHiAnime != onAnimeGG)
        #expect(Catalog.streamKey(Episode(id: "9227", number: "1"), show, .dub) != onHiAnime)
    }

    @Test func chosenSourceSticksThroughPlaysAndRelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let show = Anime(id: "frieren-481", title: "Frieren")

        let store = HistoryStore(fileURL: file)
        store.record(show, episode: Episode(id: "9227", number: "1"), mode: .sub)
        #expect(store.entry(for: show)?.chosenSource == nil)
        store.setChosenSource(.animegg, for: show)
        // playing on keeps the choice
        store.record(show, episode: Episode(id: "x-episode-2", number: "2", source: .animegg), mode: .sub)
        #expect(store.entry(for: show)?.chosenSource == .animegg)
        #expect(store.entry(for: show)?.lastEpisode == "2")
        store.saveNow()

        let reopened = HistoryStore(fileURL: file)
        #expect(reopened.entry(for: show)?.chosenSource == .animegg)
    }

    @Test func historyWithoutAChoiceStillLoads() throws {
        let old = Data(#"{"anime":{"id":"a","title":"A"},"lastEpisode":"3","mode":"sub","updated":0}"#.utf8)
        let entry = try JSONDecoder().decode(HistoryEntry.self, from: old)
        #expect(entry.chosenSource == nil)
        #expect(entry.lastEpisode == "3")
    }
}
