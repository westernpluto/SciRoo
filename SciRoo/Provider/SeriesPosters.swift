import Foundation

/// A series' poster from TheTVDB (680 × 1000, through ani.zip): the general image a series is
/// listed with (Home, Browse, search, the Library), the same for every season of it, since
/// TheTVDB keeps a show's seasons under one series. Inside a series' page each season shows its
/// own. ani.zip is keyed by MAL id and listings carry none, so a page of listings gets its MAL
/// ids from AniList by name first (24 titles a request, exact names only).
nonisolated enum SeriesPosters {
    /// One listing to look up.
    nonisolated struct Lookup: Sendable, Hashable {
        /// Its normalized title, what posters are kept by.
        let key: String
        /// What AniList is searched for: the title without "(TV)", "(Dub)" and the like.
        let query: String
        /// Names that count as the same show; `movieKeys` count only for a movie.
        let keys: Set<String>
        let movieKeys: Set<String>

        init(_ anime: Anime) {
            key = Anime.matchKey(anime.title)
            let all = anime.matchKeys
            keys = SeriesPosters.loose(all.union(all.map { SeriesGrouping.seriesKey($0, seasons: false) }))
            movieKeys = Set(all.compactMap(SeriesGrouping.withoutMovieWord))
            query = Self.searchable(anime.title)
        }

        /// "Jujutsu Kaisen (TV)" → "Jujutsu Kaisen": AniList's search wants every word.
        static func searchable(_ title: String) -> String {
            title.replacingOccurrences(of: #"\s*[\(\[](tv|dub|dubbed|sub|subbed|uncensored)[\)\]]\s*$"#, with: "",
                                       options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
        }
    }

    /// One of AniList's matches, as much as naming it takes, and its cover (for a show TheTVDB
    /// has no poster for).
    nonisolated struct Candidate: Sendable, Equatable {
        let malID: Int?
        let format: String?
        let keys: Set<String>
        var cover: URL? = nil
    }

    /// A listing's series artwork: its poster (TheTVDB's, else AniList's cover) and TheTVDB
    /// series (what tells one series from another in a list).
    nonisolated struct Artwork: Sendable, Equatable {
        var poster: URL?
        var series: Int?
        /// The series' wide background (for the home page's spotlight).
        var fanart: URL? = nil
        /// Its name as it's drawn in its titles.
        var logo: URL? = nil
    }

    /// The keys and the same without "the" ("Attack on Titan: The Final Season" is AniList's
    /// "Attack on Titan Final Season").
    static func loose(_ keys: Set<String>) -> Set<String> {
        keys.union(keys.map { $0.split(separator: " ").filter { $0 != "the" }.joined(separator: " ") }.filter { !$0.isEmpty })
    }

    static let batch = 24

    /// AniList's match by lookup key, or nil when it has none by that name. A key missing from
    /// the answer couldn't be looked up (AniList down or limiting): ask again later.
    @concurrent
    static func matches(for lookups: [Lookup]) async -> [String: Candidate?] {
        var found: [String: Candidate?] = [:]
        for start in stride(from: 0, to: lookups.count, by: batch) {
            let chunk = Array(lookups[start..<min(start + batch, lookups.count)])
            let request = searchQuery(chunk.map(\.query))
            guard let data = try? await ShowInfoProvider.query(request.query, variables: request.variables, waits: false),
                  let pages = parseSearch(data, count: chunk.count)
            else { continue }
            for (lookup, page) in zip(chunk, pages) {
                found[lookup.key] = .some(match(lookup, in: page))
            }
        }
        return found
    }

    /// The series' poster and TheTVDB series for a MAL id (from its episode guide, kept with it).
    @concurrent
    static func artwork(malID: Int) async -> Artwork {
        let guide = await EpisodeGuide.guide(malID: malID)
        return Artwork(poster: guide?.art?.poster, series: guide?.tvdbID, fanart: guide?.art?.fanart, logo: guide?.art?.logo)
    }

    /// AniList's covers by MAL id, up to 50 in one request: for shows TheTVDB has no poster for.
    @concurrent
    static func covers(malIDs: [Int]) async -> [Int: URL] {
        guard !malIDs.isEmpty,
              let data = try? await ShowInfoProvider.query(
                  "query { Page(perPage: 50) { media(idMal_in: \(Array(malIDs.prefix(50))), type: ANIME) { idMal coverImage { extraLarge large } } } }",
                  waits: false)
        else { return [:] }
        var covers: [Int: URL] = [:]
        for media in ShowInfoProvider.pageMedia(in: data) {
            let cover = media["coverImage"] as? [String: Any]
            if let id = media["idMal"] as? Int, let url = ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap(URL.init(string:)) {
                covers[id] = url
            }
        }
        return covers
    }

    /// TheTVDB's 340 × 500 version of a poster ("….jpg" → "…_t.jpg"), for a small card.
    static func thumbnail(_ poster: URL) -> URL {
        guard poster.host() == "artworks.thetvdb.com" else { return poster }
        let name = poster.deletingPathExtension().lastPathComponent
        guard !name.hasSuffix("_t") else { return poster }
        let ext = poster.pathExtension
        return poster.deletingLastPathComponent().appending(path: ext.isEmpty ? "\(name)_t" : "\(name)_t.\(ext)")
    }

    /// The listing among AniList's best matches: one of its names exactly; else, for "… Movie",
    /// a movie named without the word.
    static func match(_ lookup: Lookup, in page: [Candidate]) -> Candidate? {
        page.first { $0.malID != nil && !$0.keys.isDisjoint(with: lookup.keys) }
            ?? page.first { $0.malID != nil && $0.format == "MOVIE" && !$0.keys.isDisjoint(with: lookup.movieKeys) }
    }

    // MARK: Requests and answers (pure, covered by unit tests)

    /// A page of AniList's three best matches for each title, in one request. (A `Media(search:)`
    /// that finds nothing fails the whole request; a page comes back empty.)
    static func searchQuery(_ titles: [String]) -> (query: String, variables: [String: String]) {
        let declarations = titles.indices.map { "$s\($0): String" }.joined(separator: ", ")
        let pages = titles.indices.map {
            "m\($0): Page(perPage: 3) { media(search: $s\($0), type: ANIME, sort: SEARCH_MATCH) { idMal format title { english romaji } synonyms coverImage { extraLarge large } } }"
        }
        let variables = Dictionary(uniqueKeysWithValues: titles.enumerated().map { ("s\($0.offset)", $0.element) })
        return ("query (\(declarations)) { \(pages.joined(separator: " ")) }", variables)
    }

    /// Each title's matches, in order; nil for an answer that isn't one.
    static func parseSearch(_ data: Data, count: Int) -> [[Candidate]]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any]
        else { return nil }
        return (0..<count).map { index in
            ((payload["m\(index)"] as? [String: Any])?["media"] as? [[String: Any]] ?? []).map { media in
                let titles = media["title"] as? [String: Any]
                let names = [titles?["english"], titles?["romaji"]].compactMap { $0 as? String } + (media["synonyms"] as? [String] ?? [])
                let cover = media["coverImage"] as? [String: Any]
                return Candidate(malID: media["idMal"] as? Int, format: media["format"] as? String,
                                 keys: loose(Set(names.map(Anime.matchKey).filter { !$0.isEmpty })),
                                 cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) })
            }
        }
    }
}
