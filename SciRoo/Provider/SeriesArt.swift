import Foundation

/// A listing's series cover: the general image a series is shown with wherever it's listed
/// (Home, Browse, the Library, search), the same for each of its seasons and movies; inside a
/// series' page each season and movie has its own. It's the cover of the series' first TV season
/// on AniList, as its page's `ShowInfo.seriesCover` is, found by title (sources' listings carry no
/// AniList ids): a page of listings is looked up in a request or two, then up each match's
/// prequels a level at a time (one request a level for all of them).
nonisolated enum SeriesArt {
    /// One listing to look up.
    nonisolated struct Lookup: Sendable, Hashable {
        /// Its normalized title, what covers are kept by.
        let key: String
        /// What AniList is searched for: the title without "(TV)", "(Dub)" and the like.
        let query: String
        /// Names that count as the same show; `movieKeys` count only for a movie.
        let keys: Set<String>
        let movieKeys: Set<String>

        init(_ anime: Anime) {
            key = Anime.matchKey(anime.title)
            let all = anime.matchKeys
            keys = SeriesArt.loose(all.union(all.map { SeriesGrouping.seriesKey($0, seasons: false) }))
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

    /// An AniList entry, as much as finding its series takes.
    nonisolated struct Node: Sendable, Equatable {
        nonisolated struct Prequel: Sendable, Equatable {
            let id: Int
            let format: String?
        }

        let id: Int
        let format: String?
        let cover: URL?
        /// `Anime.matchKey` of its English and romaji titles and synonyms.
        let keys: Set<String>
        let prequels: [Prequel]

        var isSeason: Bool { ["TV", "TV_SHORT", "ONA"].contains(format ?? "") }
    }

    /// The keys and the same without "the" ("Attack on Titan: The Final Season" is AniList's
    /// "Attack on Titan Final Season").
    static func loose(_ keys: Set<String>) -> Set<String> {
        keys.union(keys.map { $0.split(separator: " ").filter { $0 != "the" }.joined(separator: " ") }.filter { !$0.isEmpty })
    }

    static let fields = "id format title { english romaji } synonyms coverImage { extraLarge large } relations { edges { relationType node { id type format } } }"
    /// Listings a request (each a small page of AniList's best matches).
    static let batch = 24

    /// Covers by lookup key: the series' cover, or nil when AniList has no show by that name (the
    /// listing keeps its own). A key missing from the answer couldn't be looked up: ask again later.
    @concurrent
    static func resolve(_ lookups: [Lookup]) async -> [String: URL?] {
        var matched: [String: Node] = [:]
        var answered: Set<String> = []
        for start in stride(from: 0, to: lookups.count, by: batch) {
            let chunk = Array(lookups[start..<min(start + batch, lookups.count)])
            let request = searchQuery(chunk.map(\.query))
            guard let data = try? await ShowInfoProvider.query(request.query, variables: request.variables, waits: false),
                  let pages = parseSearch(data, count: chunk.count)
            else { continue }
            for (lookup, page) in zip(chunk, pages) {
                answered.insert(lookup.key)
                if let node = match(lookup, in: page) { matched[lookup.key] = node }
            }
        }

        // up each match's prequels to the first season, a level at a time
        var roots = matched
        var visited = matched.mapValues { Set([$0.id]) }
        for _ in 0..<8 {
            var wanted: [String: Int] = [:]
            for (key, node) in roots {
                if let up = next(after: node), visited[key]?.contains(up) == false { wanted[key] = up }
            }
            guard !wanted.isEmpty else { break }
            let ids = Array(Set(wanted.values)).sorted()
            guard let data = try? await ShowInfoProvider.query("query { Page(perPage: 50) { media(id_in: \(ids), type: ANIME) { \(fields) } } }",
                                                               waits: false)
            else {
                // couldn't finish the walk: those are asked again later rather than kept half-way
                for key in wanted.keys { answered.remove(key) }
                break
            }
            let nodes = Dictionary(parsePage(data).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (key, id) in wanted {
                visited[key, default: []].insert(id)
                if let node = nodes[id] { roots[key] = node }
            }
        }

        var covers: [String: URL?] = [:]
        for key in answered {
            guard let node = matched[key] else {
                covers[key] = .some(nil)
                continue
            }
            covers[key] = .some(cover(of: node, root: roots[key] ?? node))
        }
        return covers
    }

    /// The series' cover when the walk reached a season; else (a run of movies, a lone movie)
    /// the show's own.
    static func cover(of node: Node, root: Node) -> URL? {
        root.isSeason ? (root.cover ?? node.cover) : node.cover
    }

    /// The prequel toward the series' first season: a TV season's earlier TV season (a TV
    /// series' first season is its first TV one, however many movies or shorts came before);
    /// else, from a short or ONA, an earlier season of any kind; and from a movie or special,
    /// whatever came before it, until a season is reached.
    static func next(after node: Node) -> Int? {
        if let tv = node.prequels.first(where: { $0.format == "TV" }) { return tv.id }
        if node.format == "TV" { return nil }
        if let season = node.prequels.first(where: { ["TV_SHORT", "ONA"].contains($0.format ?? "") }) { return season.id }
        if !node.isSeason { return node.prequels.first?.id }
        return nil
    }

    /// The listing among AniList's best matches: one of its names exactly; else, for "… Movie",
    /// a movie named without the word.
    static func match(_ lookup: Lookup, in page: [Node]) -> Node? {
        page.first { !$0.keys.isDisjoint(with: lookup.keys) }
            ?? page.first { $0.format == "MOVIE" && !$0.keys.isDisjoint(with: lookup.movieKeys) }
    }

    // MARK: Requests and answers (pure, covered by unit tests)

    /// A page of AniList's three best matches for each title, in one request. (A `Media(search:)`
    /// that finds nothing fails the whole request; a page comes back empty.)
    static func searchQuery(_ titles: [String]) -> (query: String, variables: [String: String]) {
        let declarations = titles.indices.map { "$s\($0): String" }.joined(separator: ", ")
        let pages = titles.indices.map {
            "m\($0): Page(perPage: 3) { media(search: $s\($0), type: ANIME, sort: SEARCH_MATCH) { \(fields) } }"
        }
        let variables = Dictionary(uniqueKeysWithValues: titles.enumerated().map { ("s\($0.offset)", $0.element) })
        return ("query (\(declarations)) { \(pages.joined(separator: " ")) }", variables)
    }

    /// Each title's matches, in order; nil for an answer that isn't one.
    static func parseSearch(_ data: Data, count: Int) -> [[Node]]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any]
        else { return nil }
        return (0..<count).map { index in
            ((payload["m\(index)"] as? [String: Any])?["media"] as? [[String: Any]] ?? []).compactMap(node)
        }
    }

    /// `Page.media` of an answer.
    static func parsePage(_ data: Data) -> [Node] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any]
        else { return [] }
        return (page["media"] as? [[String: Any]] ?? []).compactMap(node)
    }

    static func node(_ media: [String: Any]) -> Node? {
        guard let id = media["id"] as? Int else { return nil }
        let titles = media["title"] as? [String: Any]
        let names = [titles?["english"], titles?["romaji"]].compactMap { $0 as? String } + (media["synonyms"] as? [String] ?? [])
        let cover = media["coverImage"] as? [String: Any]
        let edges = (media["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        let prequels = edges.compactMap { edge -> Node.Prequel? in
            guard edge["relationType"] as? String == "PREQUEL", let target = edge["node"] as? [String: Any],
                  (target["type"] as? String ?? "ANIME") == "ANIME", let id = target["id"] as? Int
            else { return nil }
            return Node.Prequel(id: id, format: target["format"] as? String)
        }
        return Node(id: id, format: media["format"] as? String,
                    cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) },
                    keys: loose(Set(names.map(Anime.matchKey).filter { !$0.isEmpty })), prequels: prequels)
    }
}
