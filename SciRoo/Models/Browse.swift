import Foundation

/// A show as a list presents it: poster, episode counts and format. Lists come from AniList
/// (its shows' ids are "anilist:N", found on the sources when opened); search results from the
/// sources.
nonisolated struct BrowseItem: Identifiable, Hashable, Codable, Sendable {
    var anime: Anime
    var type: String?           // "TV", "Movie", "OVA" …
    var sub: Int?               // subtitled episodes out
    var dub: Int?               // dubbed episodes out
    var episodes: Int?          // total, when known
    var isAdult = false         // "18+"
    var rank: Int?              // Trending / Top 10 position
    /// The series' name, when it's listed as the series rather than the season (see `SeriesFolding`).
    var seriesTitle: String? = nil
    var id: String { anime.id }

}

nonisolated extension BrowseItem {
    /// "TV · 28 eps · Dub": format, episodes out, and whether there's a dub.
    var caption: String {
        var parts: [String] = []
        if let type { parts.append(type) }
        if let count = episodes ?? sub { parts.append(count == 1 ? "1 ep" : "\(count) eps") }
        if dub != nil { parts.append("Dub") }
        return parts.joined(separator: " · ")
    }
}

/// The banner carousel at the top of the home page.
nonisolated struct SpotlightItem: Identifiable, Hashable, Codable, Sendable {
    var item: BrowseItem
    var banner: URL?
    var synopsis: String?
    var aired: String?
    var id: String { item.id }
}

/// A list of shows from AniList (see `Discover`): one of its rankings, or a genre or tag.
nonisolated struct BrowseCategory: Identifiable, Hashable, Codable, Sendable {
    let title: String
    /// Which list: `trending`, `season`, `next-season`, `popular`, `top`, `movies`,
    /// `genre/<AniList genre>` or `tag/<AniList tag>`.
    let path: String
    var symbol: String = "square.grid.2x2"
    var id: String { path }

    var isGenre: Bool { path.hasPrefix("genre/") || path.hasPrefix("tag/") }
    /// A list of one kind already (no TV/Movies filter).
    var isMovies: Bool { path == "movies" }

    static let trending = BrowseCategory(title: "Trending Now", path: "trending", symbol: "chart.line.uptrend.xyaxis")
    static let thisSeason = BrowseCategory(title: "This Season", path: "season", symbol: "leaf")
    static let nextSeason = BrowseCategory(title: "Next Season", path: "next-season", symbol: "calendar")
    static let popular = BrowseCategory(title: "All-Time Popular", path: "popular", symbol: "flame")
    static let topRated = BrowseCategory(title: "Top Rated", path: "top", symbol: "star")
    static let movies = BrowseCategory(title: "Movies", path: "movies", symbol: "film")

    static let discover: [BrowseCategory] = [.trending, .thisSeason, .nextSeason, .popular, .topRated, .movies]

    static func genre(_ name: String) -> BrowseCategory {
        BrowseCategory(title: name, path: "genre/\(name)", symbol: "tag")
    }

    static func tag(_ name: String) -> BrowseCategory {
        BrowseCategory(title: name, path: "tag/\(name)", symbol: "tag")
    }

    /// AniList's genres (its adult ones aside), most browsed first, then a few of its tags that
    /// people browse by like genres.
    static let genres: [BrowseCategory] = [
        "Action", "Romance", "Comedy", "Fantasy", "Adventure", "Drama", "Slice of Life", "Sci-Fi", "Mystery",
        "Supernatural", "Psychological", "Thriller", "Horror", "Sports", "Mecha", "Music", "Mahou Shoujo",
    ].map(genre) + ["Isekai", "Shounen", "Seinen", "School", "Martial Arts", "Iyashikei", "Magic"].map(tag) // (24: whole rows of two, three, four or six)
}

/// A show standing for a list or genre on its tile.
nonisolated struct CategoryArt: Codable, Hashable, Sendable {
    var cover: URL
}

/// One page of a list.
nonisolated struct CategoryPage: Codable, Sendable {
    var items: [BrowseItem]
    var page: Int
    var lastPage: Int
    var hasMore: Bool { page < lastPage }
}

/// The home page's lists, from AniList.
nonisolated struct HomeFeed: Codable, Sendable {
    nonisolated struct Section: Identifiable, Codable, Sendable {
        let title: String
        let items: [BrowseItem]
        /// The whole list, when there's more of it to see.
        let category: BrowseCategory?
        /// A ranking (the Top 10): shown with its numbers.
        var isRanked = false
        var id: String { title }
    }

    var spotlight: [SpotlightItem] = []
    var sections: [Section] = []

    var isEmpty: Bool { spotlight.isEmpty && sections.isEmpty }
}
