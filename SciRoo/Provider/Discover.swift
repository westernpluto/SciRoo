import Foundation

/// What to watch, from AniList (the anime database behind show pages and the schedule), not
/// from a streaming site: the home page's spotlight and rows, and Browse's lists and genres. The
/// sites are only for finding and playing a show: a show from these lists is found on them when
/// it's opened (see `ListingDestination`), as one from the schedule is.
nonisolated enum Discover {
    /// What a list can be narrowed to.
    nonisolated enum Kind: String, CaseIterable, Identifiable, Codable, Sendable {
        case all = "All", tv = "TV", movies = "Movies"
        var id: String { rawValue }

        /// Its AniList filter (TV takes in TV shorts and ONA series, as the schedule's does).
        var filter: String? {
            switch self {
            case .all: nil
            case .tv: "format_in: [TV, TV_SHORT, ONA]"
            case .movies: "format: MOVIE"
            }
        }
    }

    static let pageSize = 30
    /// The spotlight's shows: trending ones with a banner.
    static let spotlightCount = 6

    // MARK: The home page

    /// The home page, in one request: what's trending (its first few with banners lead the
    /// spotlight), this season's most popular, the ten best-rated shows airing, and what's coming
    /// next season.
    @concurrent
    static func home(now: Date = .now) async throws -> HomeFeed {
        let data = try await ShowInfoProvider.query(homeQuery(now: now))
        guard let feed = parseHome(data, now: now), !feed.isEmpty else { throw ProviderError.badResponse("AniList's lists") }
        return feed
    }

    static func homeQuery(now: Date) -> String {
        let (season, year) = AnimeSchedule.Season.of(now)
        let next = season.moved(by: 1, year: year)
        let base = "type: ANIME, isAdult: false"
        return """
        query {
          trending: Page(perPage: 20) { media(\(base), sort: TRENDING_DESC) { \(AnimeSchedule.fields) bannerImage description(asHtml: false) } }
          season: Page(perPage: 20) { media(\(base), season: \(season.rawValue), seasonYear: \(year), sort: POPULARITY_DESC) { \(AnimeSchedule.fields) } }
          top: Page(perPage: 12) { media(\(base), status: RELEASING, sort: SCORE_DESC, popularity_greater: 20000) { \(AnimeSchedule.fields) averageScore } }
          lately: Page(perPage: 12) { media(\(base), status: FINISHED, format_in: [TV, ONA], startDate_greater: \(lately(before: now)), sort: SCORE_DESC, popularity_greater: 20000) { \(AnimeSchedule.fields) averageScore } }
          next: Page(perPage: 20) { media(\(base), season: \(next.season.rawValue), seasonYear: \(next.year), sort: POPULARITY_DESC) { \(AnimeSchedule.fields) } }
        }
        """
    }

    /// Six months back, as AniList writes a date (20260630).
    static func lately(before now: Date) -> Int {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now.addingTimeInterval(-183 * 86_400))
        return (day.year ?? 0) * 10_000 + (day.month ?? 1) * 100 + (day.day ?? 1)
    }

    /// The answer to `homeQuery` → the home page's lists.
    static func parseHome(_ data: Data, now: Date) -> HomeFeed? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lists = root["data"] as? [String: Any]
        else { return nil }
        func media(_ alias: String) -> [[String: Any]] {
            let shows = (lists[alias] as? [String: Any])?["media"] as? [[String: Any]] ?? []
            // one that's only been announced can trend: there's nothing to watch yet
            return alias == "trending" ? shows.filter { $0["status"] as? String != "NOT_YET_RELEASED" } : shows
        }
        func items(_ alias: String) -> [BrowseItem] {
            media(alias).compactMap(AnimeSchedule.listing).map(\.item)
        }

        var feed = HomeFeed()
        var series = Set<String>()
        feed.spotlight = media("trending").compactMap { object -> SpotlightItem? in
            guard let listing = AnimeSchedule.listing(object),
                  let banner = (object["bannerImage"] as? String).flatMap(URL.init(string:)),
                  // a series once, whichever of its seasons is first here with a picture
                  series.insert(Anime.matchKey(SeriesFolding.seriesTitle(listing.title))).inserted else { return nil }
            let synopsis = (object["description"] as? String).map(ShowInfoProvider.cleanSynopsis).flatMap { $0.isEmpty ? nil : $0 }
            let aired = listing.year.map { year in
                listing.month.map { AnimeSchedule.Season.of(month: $0).label + " \(year)" } ?? String(year)
            }
            return SpotlightItem(item: listing.item, banner: banner, synopsis: synopsis, aired: aired)
        }.prefix(spotlightCount).map { $0 }

        let next = AnimeSchedule.Season.of(now).season.moved(by: 1, year: AnimeSchedule.Season.of(now).year)
        // as a season turns, most of its shows have ended and few are airing: the best of the
        // last months make up the ten
        let airing = media("top")
        let isShort = airing.count < 10
        let best = isShort ? (airing + media("lately")).sorted { ($0["averageScore"] as? Int ?? 0) > ($1["averageScore"] as? Int ?? 0) } : airing
        let top = best.compactMap(AnimeSchedule.listing).map(\.item).prefix(10).enumerated().map { index, item in
            var item = item
            item.rank = index + 1
            return item
        }
        feed.sections = [
            .init(title: "Trending Now", items: items("trending"), category: .trending),
            .init(title: "Popular This Season", items: items("season"), category: .thisSeason),
            .init(title: !isShort ? "Top 10 Airing" : top.count == 10 ? "Top 10 Right Now" : "Top Right Now", items: top, category: nil, isRanked: true),
            .init(title: "Coming \(next.season.label) \(next.year)", items: items("next"), category: .nextSeason),
        ].filter { !$0.items.isEmpty }
        return feed
    }

    // MARK: The tiles

    /// A show for each of Browse's lists and genres, by the list's path, in one request (which
    /// gives way to a show page's when AniList is short of them).
    @concurrent
    static func art(now: Date = .now) async throws -> [String: CategoryArt] {
        let categories = BrowseCategory.discover + BrowseCategory.genres
        let art = parseArt(try await ShowInfoProvider.query(artQuery(categories, now: now), waits: false), for: categories)
        guard !art.isEmpty else { throw ProviderError.badResponse("AniList's covers") }
        return art
    }

    /// The first few of every list, each under its number.
    static func artQuery(_ categories: [BrowseCategory], now: Date) -> String {
        let lists = categories.enumerated().map { index, category in
            let request = listQuery(category, kind: .all, now: now)
            // the one list's filters, with the genre or tag written in (one request, one name each)
            var filters = request.filters
            for (name, value) in request.variables { filters = filters.replacingOccurrences(of: "$" + name, with: "\"\(value)\"") }
            return "l\(index): Page(perPage: 6) { media(type: ANIME, isAdult: false, \(filters)) { id coverImage { large } } }"
        }
        return "query { \(lists.joined(separator: " ")) }"
    }

    /// Each list's best-known show that isn't on another's tile already.
    static func parseArt(_ data: Data, for categories: [BrowseCategory]) -> [String: CategoryArt] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lists = root["data"] as? [String: Any]
        else { return [:] }
        var used = Set<Int>(), art: [String: CategoryArt] = [:]
        for (index, category) in categories.enumerated() {
            let shows = ((lists["l\(index)"] as? [String: Any])?["media"] as? [[String: Any]] ?? []).compactMap { show -> (id: Int, cover: URL)? in
                guard let id = show["id"] as? Int,
                      let cover = ((show["coverImage"] as? [String: Any])?["large"] as? String).flatMap(URL.init(string:)) else { return nil }
                return (id, cover)
            }
            guard let show = shows.first(where: { !used.contains($0.id) }) ?? shows.first else { continue }
            used.insert(show.id)
            art[category.path] = CategoryArt(cover: show.cover)
        }
        return art
    }

    // MARK: A list

    /// One page of a list (30 shows), narrowed to a kind of show; kept ten minutes unless `fresh`.
    @concurrent
    static func page(_ category: BrowseCategory, kind: Kind = .all, page: Int = 1, fresh: Bool = false,
                     now: Date = .now) async throws -> CategoryPage {
        let key = "\(category.path)|\(kind.rawValue)|\(page)"
        if !fresh, let kept = pages.value(for: key) { return kept }
        let request = listQuery(category, kind: kind, now: now)
        do {
            let data = try await ShowInfoProvider.query(request.query, variables: request.variables, integers: ["page": page])
            guard let found = AnimeSchedule.parse(data) else { throw ProviderError.badResponse("AniList's \(category.title)") }
            let result = CategoryPage(items: found.listings.map(\.item), page: page, lastPage: found.hasMore ? page + 1 : page)
            pages.store(result, for: key)
            if page == 1 { save(result, key) }
            return result
        } catch let error where !(error is CancellationError) {
            // AniList wants a moment (it allows so many requests a minute), or can't be reached: the
            // list as it was last time rather than none
            if page == 1, let last = saved(key) { return last }
            throw error
        }
    }

    // MARK: A list as it was

    private static func file(_ key: String) -> URL {
        let name = String(key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" })
        return AppFolders.caches.appending(path: "lists/\(name).json")
    }

    private static func save(_ page: CategoryPage, _ key: String) {
        let file = file(key)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(page).write(to: file, options: .atomic)
    }

    private static func saved(_ key: String) -> CategoryPage? {
        (try? Data(contentsOf: file(key))).flatMap { try? JSONDecoder().decode(CategoryPage.self, from: $0) }
    }

    /// The list's query (a page of it, `$page`), and the genre or tag it names, as a variable.
    static func listQuery(_ category: BrowseCategory, kind: Kind, now: Date) -> (query: String, variables: [String: String], filters: String) {
        let (season, year) = AnimeSchedule.Season.of(now)
        var filters: [String]
        var variables: [String: String] = [:]
        switch category.path {
        case "trending":
            filters = ["sort: TRENDING_DESC"]
        case "season":
            filters = ["season: \(season.rawValue)", "seasonYear: \(year)", "sort: POPULARITY_DESC"]
        case "next-season":
            let next = season.moved(by: 1, year: year)
            filters = ["season: \(next.season.rawValue)", "seasonYear: \(next.year)", "sort: POPULARITY_DESC"]
        case "top":
            filters = ["sort: SCORE_DESC", "popularity_greater: 10000"]
        case "movies":
            filters = ["format: MOVIE", "sort: POPULARITY_DESC"]
        case let path where path.hasPrefix("genre/"):
            filters = ["genre: $name", "sort: POPULARITY_DESC"]
            variables["name"] = String(path.dropFirst("genre/".count))
        case let path where path.hasPrefix("tag/"):
            filters = ["tag: $name", "sort: POPULARITY_DESC"]
            variables["name"] = String(path.dropFirst("tag/".count))
        default: // popular
            filters = ["sort: POPULARITY_DESC"]
        }
        if !category.isMovies, let filter = kind.filter { filters.append(filter) }
        let declared = variables.isEmpty ? "$page: Int" : "$page: Int, $name: String"
        let query = "query (\(declared)) { Page(page: $page, perPage: \(pageSize)) { pageInfo { hasNextPage } media(type: ANIME, isAdult: false, \(filters.joined(separator: ", "))) { \(AnimeSchedule.fields) } } }"
        return (query, variables, filters.joined(separator: ", "))
    }

    private static let pages = TimedCache<CategoryPage>(lifetime: 600, limit: 60)
}
