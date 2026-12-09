import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// Finds a show's MyAnimeList id on AniList when the source didn't give one (AnimeHeaven and
/// AnimeGG don't), so AniSkip works for every source. Only an exact title match counts (English,
/// romaji or a synonym): AniList's search puts related mini-anime and recaps first, and wrong skip
/// times are worse than none. A "(TV)" or "(Dub)" on the source's title doesn't count against it,
/// and "… Movie" matches a movie AniList names without the word.
nonisolated enum MALLookup {
    @concurrent
    static func malID(for anime: Anime) async -> Int? {
        if let known = LookupCache.shared.lookup(anime.id) { return known }
        let keys = anime.matchKeys
        let bare = keys.union(keys.map { SeriesGrouping.seriesKey($0, seasons: false) })
        let movie = Set(keys.compactMap(SeriesGrouping.withoutMovieWord))
        // AniList's search wants every word: "Jujutsu Kaisen 0 Movie" and "Jujutsu Kaisen (TV)"
        // find nothing, so their bare titles are tried after the source's own
        let own = Anime.matchKey(anime.title)
        let bareTitles = [SeriesGrouping.withoutMovieWord(own), SeriesGrouping.seriesKey(own, seasons: false)]
            .compactMap { $0 }.filter { $0 != own }
        var queries: [String] = []
        for title in Array(([anime.title] + anime.altTitles).prefix(3)) + bareTitles where !queries.contains(title) {
            queries.append(title)
        }
        var found: Int?
        for title in queries where found == nil {
            guard let data = try? await search(title) else { continue }
            found = match(in: data, keys: bare, movieKeys: movie)
        }
        LookupCache.shared.store(found, for: anime.id)
        return found
    }

    /// The MAL id of the first result whose title is one of `keys` (normalized titles); else of
    /// the first movie whose title is one of `movieKeys`.
    static func match(in data: Data, keys: Set<String>, movieKeys: Set<String> = []) -> Int? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        func names(_ media: Response.Media) -> Set<String> {
            Set(([media.title.english, media.title.romaji].compactMap { $0 } + (media.synonyms ?? [])).map(Anime.matchKey))
        }
        if let exact = response.data.page.media.first(where: { $0.idMal != nil && !names($0).isDisjoint(with: keys) }) {
            return exact.idMal
        }
        return response.data.page.media.first { media in
            media.idMal != nil && media.format == "MOVIE" && !names(media).isDisjoint(with: movieKeys)
        }?.idMal
    }

    @concurrent
    private static func search(_ title: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = [
            "query": "query($s:String){Page(perPage:8){media(search:$s,type:ANIME){idMal format title{romaji english} synonyms}}}",
            "variables": ["s": title],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProviderError.badResponse("AniList") }
        return data
    }

    nonisolated private struct Response: Decodable {
        nonisolated struct Payload: Decodable {
            let page: Page
            enum CodingKeys: String, CodingKey { case page = "Page" }
        }
        nonisolated struct Page: Decodable { let media: [Media] }
        nonisolated struct Media: Decodable {
            nonisolated struct Title: Decodable { let romaji: String?; let english: String? }
            let idMal: Int?
            var format: String?
            let title: Title
            let synonyms: [String]?
        }
        let data: Payload
    }
}

/// MAL ids looked up during this run (a miss is remembered too, so a show isn't searched twice).
nonisolated private final class LookupCache: @unchecked Sendable {
    static let shared = LookupCache()
    private let lock = NSLock()
    private var ids: [String: Int?] = [:]

    func lookup(_ id: String) -> Int?? { lock.withLock { ids[id] } }
    func store(_ malID: Int?, for id: String) { lock.withLock { ids[id] = .some(malID) } }
}
