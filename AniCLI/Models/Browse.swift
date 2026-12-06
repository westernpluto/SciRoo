import Foundation

/// A show as a listing presents it: poster, episode counts and format.
nonisolated struct BrowseItem: Identifiable, Hashable, Sendable {
    var anime: Anime
    var type: String?           // "TV", "Movie", "OVA" …
    var sub: Int?               // subtitled episodes out
    var dub: Int?               // dubbed episodes out
    var episodes: Int?          // total, when known
    var isAdult = false         // "18+"
    var rank: Int?              // Trending / Top 10 position
    var id: String { anime.id }

    /// "TV · 12 sub · 8 dub"
    var summary: String {
        var parts: [String] = []
        if let type { parts.append(type) }
        if let sub { parts.append("\(sub) sub") }
        if let dub { parts.append("\(dub) dub") }
        return parts.joined(separator: " · ")
    }
}

/// The big banner carousel at the top of the home page.
nonisolated struct SpotlightItem: Identifiable, Hashable, Sendable {
    var item: BrowseItem
    var banner: URL?
    var synopsis: String?
    var aired: String?
    var id: String { item.id }
}

/// A listing on the site: a fixed category ("Most Popular") or a genre.
nonisolated struct BrowseCategory: Identifiable, Hashable, Codable, Sendable {
    let title: String
    /// Path on the site, e.g. `most-popular` or `genres/action`.
    let path: String
    var symbol: String = "square.grid.2x2"
    var id: String { path }

    var isGenre: Bool { path.hasPrefix("genres/") }

    static let topAiring = BrowseCategory(title: "Top Airing", path: "top-airing", symbol: "dot.radiowaves.left.and.right")
    static let mostPopular = BrowseCategory(title: "Most Popular", path: "most-popular", symbol: "flame")
    static let mostFavorite = BrowseCategory(title: "Most Favorite", path: "most-favorite", symbol: "heart")
    static let latestEpisodes = BrowseCategory(title: "Latest Episodes", path: "recently-updated", symbol: "clock.badge")
    static let newAnime = BrowseCategory(title: "New Anime", path: "new-anime", symbol: "sparkles")
    static let latestCompleted = BrowseCategory(title: "Latest Completed", path: "latest-completed", symbol: "checkmark.seal")
    static let topUpcoming = BrowseCategory(title: "Top Upcoming", path: "top-upcoming", symbol: "calendar")
    static let movies = BrowseCategory(title: "Movies", path: "movie", symbol: "film")
    static let tvSeries = BrowseCategory(title: "TV Series", path: "tv", symbol: "tv")
    static let ovas = BrowseCategory(title: "OVAs", path: "ova", symbol: "opticaldisc")
    static let onas = BrowseCategory(title: "ONAs", path: "ona", symbol: "globe")
    static let specials = BrowseCategory(title: "Specials", path: "special", symbol: "star")
    static let subbed = BrowseCategory(title: "Subbed", path: "subbed-anime", symbol: "captions.bubble")
    static let dubbed = BrowseCategory(title: "Dubbed", path: "dubbed-anime", symbol: "person.wave.2")

    static let discover: [BrowseCategory] = [.topAiring, .mostPopular, .latestEpisodes, .newAnime,
                                             .latestCompleted, .topUpcoming, .mostFavorite]
    static let formats: [BrowseCategory] = [.tvSeries, .movies, .ovas, .onas, .specials]
    static let audio: [BrowseCategory] = [.subbed, .dubbed]

    static func genre(_ title: String, slug: String) -> BrowseCategory {
        BrowseCategory(title: title, path: "genres/\(slug)", symbol: "tag")
    }

    /// The site's genre list (2026-12-06), used until the home page has been loaded.
    static let fallbackGenres: [BrowseCategory] = [
        ("Action", "action"), ("Adventure", "adventure"), ("Comedy", "comedy"), ("Drama", "drama"),
        ("Fantasy", "fantasy"), ("Romance", "romance"), ("Sci-Fi", "sci-fi"), ("Slice of Life", "slice-of-life"),
        ("Mystery", "mystery"), ("Horror", "horror"), ("Psychological", "psychological"), ("Thriller", "thriller"),
        ("Supernatural", "supernatural"), ("Sports", "sports"), ("Isekai", "isekai"), ("Mecha", "mecha"),
        ("Music", "music"), ("School", "school"), ("Shounen", "shounen"), ("Seinen", "seinen"),
        ("Shoujo", "shoujo"), ("Josei", "josei"), ("Martial Arts", "martial-arts"), ("Military", "military"),
        ("Super Power", "super-power"), ("Magic", "magic"), ("Mythology", "mythology"), ("Space", "space"),
        ("Time Travel", "time-travel"), ("Vampire", "vampire"), ("Kids", "kids"), ("Parody", "parody"),
    ].map { genre($0.0, slug: $0.1) }
}

/// One page of a category listing.
nonisolated struct CategoryPage: Sendable {
    var items: [BrowseItem]
    var page: Int
    var lastPage: Int
    var hasMore: Bool { page < lastPage }
}

/// Everything on the site's home page.
nonisolated struct HomeFeed: Sendable {
    nonisolated struct Section: Identifiable, Sendable {
        let title: String
        let items: [BrowseItem]
        /// "View more" listing, when the site links one.
        let category: BrowseCategory?
        var id: String { title }
    }

    nonisolated enum Period: String, CaseIterable, Identifiable, Sendable {
        case day = "Today", week = "Week", month = "Month"
        var id: String { rawValue }
    }

    var spotlight: [SpotlightItem] = []
    var trending: [BrowseItem] = []
    var sections: [Section] = []
    var top10: [Period: [BrowseItem]] = [:]
    var genres: [BrowseCategory] = []

    var isEmpty: Bool { spotlight.isEmpty && trending.isEmpty && sections.isEmpty }
}
