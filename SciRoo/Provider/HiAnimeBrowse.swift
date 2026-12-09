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
        let scanner = ByteScanner(html)

        // Section headings, in page order: "Trending", "Top Airing", "Latest Episode", … (byte
        // offsets: where each starts, and where its markup ends)
        var headings: [(title: String, start: Int, end: Int)] = []
        for (marker, closing) in [(#"<h2 class="cat-heading">"#, "</h2>"), (#"class="anif-block-header">"#, "<")] {
            for start in scanner.all(Array(marker.utf8)) {
                let from = start + marker.utf8.count
                guard let tag = scanner.find("<", in: from..<scanner.count), scanner.starts(with: closing, at: tag) else { continue }
                let title = scanner.string(from..<tag).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                headings.append((title.htmlDecoded, start, tag + closing.utf8.count))
            }
        }
        headings.sort { $0.start < $1.start }

        // Spotlight: the slider above the first heading.
        let slider = #"id="slider""#
        if let found = scanner.find(slider, in: 0..<scanner.count) {
            let from = found + slider.utf8.count
            let end = headings.first(where: { $0.start > from })?.start ?? scanner.count
            feed.spotlight = scanner.string(from..<end)
                .components(separatedBy: "class=\"deslide-item\"").dropFirst()
                .compactMap(parseSpotlight)
        }

        for (index, heading) in headings.enumerated() {
            let end = index + 1 < headings.count ? headings[index + 1].start : scanner.count
            let chunk = scanner.string(heading.end..<max(end, heading.end))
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
        let scanner = ByteScanner(html)
        let positions = itemStarts(scanner)
        var seen = Set<String>()
        var items: [BrowseItem] = []
        for (index, start) in positions.enumerated() {
            let end = index + 1 < positions.count ? positions[index + 1] : scanner.count
            guard let item = parseItem(scanner.string(start..<end)), seen.insert(item.id).inserted else { continue }
            items.append(item)
        }
        return items
    }

    /// Where each card starts: `<div class="flw-item…`, `<li>`, `<li class="…">` or
    /// `<div class="item">`. A literal scan: a lookahead regex retried at every position of a
    /// 400 KB page cost most of the home page's parse.
    static func itemStarts(_ scanner: ByteScanner) -> [Int] {
        var starts = scanner.all(Array(#"<div class="flw-item"#.utf8)) + scanner.all(Array(#"<div class="item">"#.utf8))
        let quote = UInt8(ascii: "\""), close = UInt8(ascii: ">")
        let liClass = Array(#" class=""#.utf8)
        for li in scanner.all(Array("<li".utf8)) {
            let after = li + 3
            guard after < scanner.count else { continue }
            if scanner.bytes[after] == close {
                starts.append(li) // <li>
            } else if scanner.bytes[after...].starts(with: liClass) {
                // <li class="…"> with nothing after the class
                let valueStart = after + liClass.count
                if let end = scanner.find([quote], in: valueStart..<scanner.count),
                   end + 1 < scanner.count, scanner.bytes[end + 1] == close {
                    starts.append(li)
                }
            }
        }
        return starts.sorted()
    }

    /// One show from its listing markup (grid card, sidebar row, trending slide or top-10 row).
    /// Most chunks on a page aren't cards (menus, pagination), so those are turned away with a
    /// literal check before any regex runs; the simple fields are read literally too.
    static func parseItem(_ chunk: String) -> BrowseItem? {
        let scanner = ByteScanner(chunk)
        guard let link = linkAndTitle(in: scanner), let slug = slug(fromLink: link.href), !link.title.isEmpty else { return nil }

        let title = link.title.htmlDecoded
        var item = BrowseItem(anime: Anime(id: slug, title: title, source: .hianime,
                                           poster: posterURL(in: scanner), altTitles: japaneseName(in: scanner, besides: title)))
        item.type = text(after: #"class="fdi-item">"#, in: scanner).map { type in
            // "TV (? eps)" on upcoming shows: the count isn't known yet
            type.contains("(?") ? type.replacingOccurrences(of: #"\s*\(\?\s*eps\)"#, with: "", options: .regularExpression) : type
        }
        item.sub = number(after: "tick-sub", in: scanner)
        item.dub = number(after: "tick-dub", in: scanner)
        item.episodes = number(after: "tick-eps", in: scanner)
        item.isAdult = scanner.contains("tick-rate\">18+")
        item.rank = rank(in: scanner)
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
        posterURL(in: ByteScanner(chunk))
    }

    /// The card's link and title: `<h3 class="film-name"> <a href="…" title="…"`, else
    /// `<a href="…" class="film-poster" title="…"` (top-10 rows).
    static func linkAndTitle(in scanner: ByteScanner) -> (href: String, title: String)? {
        // after `<a`, one or more spaces, then each attribute with spaces between
        func attributes(after anchor: Int, _ names: [String]) -> [String]? {
            var index = anchor
            var values: [String] = []
            for name in names {
                let spaced = scanner.skipSpaces(from: index)
                guard spaced > index, let value = scanner.attribute(named: name, at: spaced) else { return nil }
                values.append(value.value)
                index = value.end
            }
            return values
        }
        let heading = #"<h3 class="film-name">"#
        for start in scanner.all(Array(heading.utf8)) {
            let anchor = scanner.skipSpaces(from: start + heading.utf8.count)
            guard scanner.starts(with: "<a", at: anchor),
                  let values = attributes(after: anchor + 2, ["href", "title"])
            else { continue }
            return (values[0], values[1])
        }
        guard scanner.contains("film-poster") else { return nil }
        for anchor in scanner.all(Array("<a".utf8)) {
            guard let values = attributes(after: anchor + 2, ["href", "class", "title"]), values[1] == "film-poster" else { continue }
            return (values[0], values[2])
        }
        return nil
    }

    /// The `<img … film-poster-img …>` tag's `data-src` (or `src`).
    private static func posterURL(in scanner: ByteScanner) -> URL? {
        guard let marker = scanner.find("film-poster-img", in: 0..<scanner.count) else { return nil }
        let open = Array("<img".utf8)
        var start = marker
        while start >= 0, !scanner.bytes[start...].starts(with: open) {
            if scanner.bytes[start] == UInt8(ascii: ">") { return nil } // not inside an <img> tag
            start -= 1
        }
        guard start >= 0, let end = scanner.find(">", in: marker..<scanner.count) else { return nil }
        let tag = start..<(end + 1)
        let source = scanner.attribute("data-src", in: tag)?.value ?? scanner.attribute(" src", in: tag)?.value
        return source.flatMap { $0.isEmpty ? nil : URL(string: $0.htmlDecoded, relativeTo: base)?.absoluteURL }
    }

    /// `data-jname`: the romanized Japanese title, which helps match the show on other sources.
    private static func japaneseName(in chunk: String, besides title: String) -> [String] {
        japaneseName(in: ByteScanner(chunk), besides: title)
    }

    private static func japaneseName(in scanner: ByteScanner, besides title: String) -> [String] {
        guard let name = scanner.attribute("data-jname", in: 0..<scanner.count)?.value.htmlDecoded
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name != title
        else { return [] }
        return [name]
    }

    private static func number(after marker: String, in chunk: String) -> Int? {
        number(after: marker, in: ByteScanner(chunk))
    }

    /// `tick-sub"> <i class="…"></i> 12`: the count after a badge, past an optional icon.
    private static func number(after marker: String, in scanner: ByteScanner) -> Int? {
        for start in scanner.all(Array((marker + "\">").utf8)) {
            var index = scanner.skipSpaces(from: start + marker.utf8.count + 2)
            if scanner.starts(with: "<i", at: index) {
                guard let close = scanner.find(">", in: index..<scanner.count) else { continue }
                index = scanner.skipSpaces(from: close + 1)
                guard scanner.starts(with: "</i>", at: index) else { continue }
                index = scanner.skipSpaces(from: index + 4)
            }
            if let number = scanner.digits(at: index) { return number.value }
        }
        return nil
    }

    /// The text right after `marker`, up to the next tag, trimmed (nil when there's none).
    private static func text(after marker: String, in scanner: ByteScanner) -> String? {
        for start in scanner.all(Array(marker.utf8)) {
            let from = start + marker.utf8.count
            let end = scanner.find("<", in: from..<scanner.count) ?? scanner.count
            let text = scanner.string(from..<end).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// A Top 10 or trending position: `class="number"><span>3` (or `film-number`).
    private static func rank(in scanner: ByteScanner) -> Int? {
        for marker in [#"class="number">"#, #"class="film-number">"#] {
            for start in scanner.all(Array(marker.utf8)) {
                var index = scanner.skipSpaces(from: start + marker.utf8.count)
                guard scanner.starts(with: "<span>", at: index) else { continue }
                index = scanner.skipSpaces(from: index + 6)
                if let number = scanner.digits(at: index) { return number.value }
            }
        }
        return nil
    }

    static func viewMoreForTests(in chunk: String, title: String) -> BrowseCategory? {
        viewMore(in: chunk, title: title)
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
