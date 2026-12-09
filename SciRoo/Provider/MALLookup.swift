import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// Finds a show's MyAnimeList id on AniList when the source didn't give one (AnimeHeaven and
/// AnimeGG don't), so AniSkip works for every source. Only an exact title match counts (English,
/// romaji or a synonym): AniList's search puts related mini-anime and recaps first, and wrong skip
/// times are worse than none.
nonisolated enum MALLookup {
    @concurrent
    static func malID(for anime: Anime) async -> Int? {
        if let known = LookupCache.shared.lookup(anime.id) { return known }
        let keys = anime.matchKeys
        var found: Int?
        for title in ([anime.title] + anime.altTitles).prefix(3) where found == nil {
            guard let data = try? await search(title) else { continue }
            found = match(in: data, keys: keys)
        }
        LookupCache.shared.store(found, for: anime.id)
        return found
    }

    /// The MAL id of the first result whose title is one of `keys` (normalized titles).
    static func match(in data: Data, keys: Set<String>) -> Int? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        for media in response.data.page.media {
            guard let id = media.idMal else { continue }
            let names = [media.title.english, media.title.romaji].compactMap { $0 } + (media.synonyms ?? [])
            if !Set(names.map(Anime.matchKey)).isDisjoint(with: keys) { return id }
        }
        return nil
    }

    @concurrent
    private static func search(_ title: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = [
            "query": "query($s:String){Page(perPage:8){media(search:$s,type:ANIME){idMal title{romaji english} synonyms}}}",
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
