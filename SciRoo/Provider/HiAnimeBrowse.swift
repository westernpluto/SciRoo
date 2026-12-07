import Foundation

/// hianime's home page and category listings (ani-cli has no browse mode; this reads the same
/// site the scraper uses). Every listing on the site uses the same item markup: a `film-poster`
/// image plus a `film-name` link, with sub/dub/episode ticks and a format label.
nonisolated extension HiAnime {
    @concurrent
    func home() async throws -> HomeFeed {
        let page = try await get(base.appending(path: "home"))
        let feed = Self.parseHome(page)
        guard !feed.isEmpty else { throw ProviderError.badResponse("the home page") }
        return feed
    }

    /// One page of a listing such as `most-popular` or `genres/action` (30 shows a page), kept
    /// for five minutes unless `fresh`.
    @concurrent
    func category(_ category: BrowseCategory, page: Int = 1, fresh: Bool = false) async throws -> CategoryPage {
        let key = "\(category.path)|\(page)"
        if !fresh, let kept = Self.pages.value(for: key) { return kept }
        var url = base.appending(path: category.path)
        if page > 1 { url.append(queryItems: [URLQueryItem(name: "page", value: String(page))]) }
        let html = try await get(url)
        let parsed = Self.parseCategoryPage(html, page: page)
        if !parsed.items.isEmpty { Self.pages.store(parsed, for: key) }
        return parsed
    }

    private static let pages = TimedCache<CategoryPage>()

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseHome(_ html: String) -> HomeFeed {
        var feed = HomeFeed()

        // Section headings, in page order: "Trending", "Top Airing", "Latest Episode", …
        let headingPattern = #"<h2 class="cat-heading">\s*([^<]+?)\s*</h2>|class="anif-block-header">\s*([^<]+?)\s*<"#
        let matches = html.regexMatches(headingPattern)
        let headings: [(title: String, start: String.Index, end: String.Index)] = matches.compactMap { match in
            guard let range = Range(match.range, in: html) else { return nil }
            let group = match.range(at: 1).location != NSNotFound ? 1 : 2
            guard let titleRange = Range(match.range(at: group), in: html) else { return nil }
            return (String(html[titleRange]).htmlDecoded, range.lowerBound, range.upperBound)
        }

        // Spotlight: the slider above the first heading.
        if let slider = html.range(of: "id=\"slider\"") {
            let end = headings.first(where: { $0.start > slider.upperBound })?.start ?? html.endIndex
            feed.spotlight = String(html[slider.upperBound..<end])
                .components(separatedBy: "class=\"deslide-item\"").dropFirst()
                .compactMap(parseSpotlight)
        }

        for (index, heading) in headings.enumerated() {
            let end = index + 1 < headings.count ? headings[index + 1].start : html.endIndex
            let chunk = String(html[heading.end..<end])
            switch heading.title.lowercased() {
            case "trending":
                feed.trending = parseItems(chunk)
            case "genres":
                feed.genres = parseGenres(chunk)
            case "top 10":
                for period in HomeFeed.Period.allCases {
                    let id = "id=\"top-viewed-\(period == .day ? "day" : period == .week ? "week" : "month")\""
                    guard let start = chunk.range(of: id) else { continue }
                    let rest = chunk[start.upperBound...]
                    let stop = rest.range(of: "id=\"top-viewed-")?.lowerBound ?? rest.endIndex
                    feed.top10[period] = parseItems(String(rest[..<stop]))
                }
            default:
                let items = parseItems(chunk)
                guard !items.isEmpty else { continue }
                feed.sections.append(.init(title: heading.title, items: items, category: viewMore(in: chunk, title: heading.title)))
            }
        }
        return feed
    }

    static func parseCategoryPage(_ html: String, page: Int) -> CategoryPage {
        var main = html
        // the sidebar repeats item markup (top 10 etc.)
        if let sidebar = main.range(of: "id=\"main-sidebar\"") { main = String(main[..<sidebar.lowerBound]) }
        let items = parseItems(main)
        var lastPage = page
        if let pagination = html.range(of: "class=\"pagination") {
            let numbers = String(html[pagination.lowerBound...].prefix(4000))
                .allCaptures(#"[?&]page=(\d+)"#, options: []).compactMap { $0.first.flatMap { Int($0) } }
            lastPage = max(page, numbers.max() ?? page)
        }
        return CategoryPage(items: items, page: page, lastPage: lastPage)
    }

    /// Every show in a block of listing markup, in order, without repeats.
    static func parseItems(_ html: String) -> [BrowseItem] {
        let starts = #"(?=<div class="flw-item|<li(?: class="[^"]*")?>|<div class="item">)"#
        let positions = html.regexMatches(starts).compactMap { Range($0.range, in: html)?.lowerBound }
        var seen = Set<String>()
        var items: [BrowseItem] = []
        for (index, start) in positions.enumerated() {
            let end = index + 1 < positions.count ? positions[index + 1] : html.endIndex
            guard let item = parseItem(String(html[start..<end])), seen.insert(item.id).inserted else { continue }
            items.append(item)
        }
        return items
    }

    /// One show from its listing markup (grid card, sidebar row, trending slide or top-10 row).
    static func parseItem(_ chunk: String) -> BrowseItem? {
        let link = chunk.captures(#"<h3 class="film-name">\s*<a\s+href="([^"]*)"\s+title="([^"]*)""#)
            ?? chunk.captures(#"<a\s+href="([^"]*)"\s+class="film-poster"\s+title="([^"]*)""#)
        guard let link, let slug = slug(fromLink: link[0]), !link[1].isEmpty else { return nil }

        let title = link[1].htmlDecoded
        var item = BrowseItem(anime: Anime(id: slug, title: title, source: .hianime,
                                           poster: posterURL(in: chunk), altTitles: japaneseName(in: chunk, besides: title)))
        // "TV (? eps)" on upcoming shows: the count isn't known yet
        item.type = chunk.captures(#"class="fdi-item">\s*([^<]+?)\s*<"#)?.first?
            .replacingOccurrences(of: #"\s*\(\?\s*eps\)"#, with: "", options: .regularExpression)
        item.sub = number(after: "tick-sub", in: chunk)
        item.dub = number(after: "tick-dub", in: chunk)
        item.episodes = chunk.captures(#"tick-eps">\s*(\d+)"#)?.first.flatMap { Int($0) }
        item.isAdult = chunk.contains("tick-rate\">18+")
        item.rank = chunk.captures(#"(?:class="number"|class="film-number")>\s*<span>\s*(\d+)"#)?.first.flatMap { Int($0) }
        return item
    }

    static func parseSpotlight(_ chunk: String) -> SpotlightItem? {
        guard let href = chunk.captures(#"<a\s+href="([^"]*)"\s+class="btn btn-secondary"#)?.first
                ?? chunk.captures(#"<a\s+href="([^"]*/watch/[^"]*)""#)?.first,
              let slug = slug(fromLink: href),
              let title = chunk.captures(#"desi-head-title[^>]*>\s*([^<]+?)\s*<"#)?.first
        else { return nil }
        let banner = posterURL(in: chunk)
        var item = BrowseItem(anime: Anime(id: slug, title: title.htmlDecoded, source: .hianime,
                                           altTitles: japaneseName(in: chunk, besides: title.htmlDecoded)))
        item.type = chunk.captures(#"fa-play-circle[^>]*></i>\s*([^<]+?)\s*<"#)?.first
        item.sub = number(after: "tick-sub", in: chunk)
        item.dub = number(after: "tick-dub", in: chunk)
        item.rank = chunk.captures(#"#(\d+) Spotlight"#)?.first.flatMap { Int($0) }
        let synopsis = chunk.captures(#"desi-description">\s*([^<]*?)\s*<"#)?.first?.htmlDecoded
        let aired = chunk.captures(#"fa-calendar[^>]*></i>\s*([^<]+?)\s*<"#)?.first
        return SpotlightItem(item: item, banner: banner, synopsis: synopsis.flatMap { $0.isEmpty ? nil : $0 }, aired: aired)
    }

    /// Single genres from the genre list (combinations like "Action , Adventure" are skipped).
    static func parseGenres(_ chunk: String) -> [BrowseCategory] {
        var seen = Set<String>()
        return chunk.allCaptures(#"href="[^"]*/genres/([a-z0-9-]+)"\s+title="([^"]*)""#, options: []).compactMap { capture in
            let title = capture[1].htmlDecoded.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, !title.contains(","), title.lowercased() != "unknown",
                  seen.insert(capture[0]).inserted
            else { return nil }
            return BrowseCategory.genre(title, slug: capture[0])
        }
    }

    // MARK: Helpers

    /// `https://hianime.fm/one-piece-1`, `/watch/one-piece-1?ep=2` → `one-piece-1`
    static func slug(fromLink link: String) -> String? {
        let path = link.components(separatedBy: "?")[0].components(separatedBy: "#")[0]
        let slug = path.split(separator: "/").last.map(String.init) ?? ""
        return slug.isEmpty || slug.contains(".") && !slug.contains("-") ? nil : slug
    }

    private static func posterURL(in chunk: String) -> URL? {
        guard let tag = chunk.captures(#"(<img[^>]*film-poster-img[^>]*>)"#)?.first else { return nil }
        let source = tag.captures(#"data-src="([^"]+)""#)?.first ?? tag.captures(#"\ssrc="([^"]+)""#)?.first
        return source.flatMap { URL(string: $0.htmlDecoded, relativeTo: base)?.absoluteURL }
    }

    /// `data-jname`: the romanized Japanese title, which helps match the show on other sources.
    private static func japaneseName(in chunk: String, besides title: String) -> [String] {
        guard let name = chunk.captures(#"data-jname="([^"]*)""#)?.first?.htmlDecoded
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name != title
        else { return [] }
        return [name]
    }

    private static func number(after marker: String, in chunk: String) -> Int? {
        chunk.captures(marker + #"">\s*(?:<i[^>]*>\s*</i>)?\s*(\d+)"#)?.first.flatMap { Int($0) }
    }

    /// The section's "View more" link, matched to a known category where possible.
    private static func viewMore(in chunk: String, title: String) -> BrowseCategory? {
        guard let href = chunk.captures(#"(?:viewmore|more)"\s*>\s*<a[^>]*href="([^"]+)""#)?.first,
              let path = URL(string: href, relativeTo: base)?.path().trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              !path.isEmpty
        else { return nil }
        let known = BrowseCategory.discover + BrowseCategory.formats + BrowseCategory.audio
        return known.first { $0.path == path } ?? BrowseCategory(title: title, path: path)
    }
}
