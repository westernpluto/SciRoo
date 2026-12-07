import Foundation

/// AnimeGG (animegg.org): subbed and dubbed episodes as MP4 files in 360p–1080p. Plain HTML,
/// checked on 2026-12-07:
///
/// - search: `search/?q=…` → `<a href="/series/<slug>">` cards with a cover, `<h2>Title</h2>` and
///   "Alt Titles : …; …" (which helps match the show on other sources)
/// - show: `series/<slug>` → `<a href="/<slug>-episode-<n>" class="anm_det_pop">`
/// - episode: `<slug>-episode-<n>` → `id="subbed-Animegg"` / `id="dubbed-Animegg"` panes, each
///   with an `<iframe src="/embed/<id>">`
/// - embed: `videoSources = [{file: "/play/<id>/video.mp4?for=…", label: "720p", …}, …]`
///   (the `/play/` link redirects to the file host)
nonisolated struct AnimeGG: Sendable {
    static let shared = AnimeGG()
    static var base: URL { SiteAddress.current(for: .animegg) }

    @concurrent
    func search(_ query: String) async throws -> [Anime] {
        let url = Self.base.appending(path: "search/").appending(queryItems: [URLQueryItem(name: "q", value: query)])
        return Self.parseSearchResults(try await ProviderHTTP.fetch(url).body)
    }

    @concurrent
    func episodes(for anime: Anime) async throws -> [Episode] {
        guard let slug = anime.path ?? Self.siteSlug(of: anime) else { throw ProviderError.badResponse("AnimeGG") }
        return Self.parseEpisodes(try await ProviderHTTP.fetch(Self.base.appending(path: "series/\(slug)")).body)
    }

    @concurrent
    func stream(for episode: Episode, mode: AudioMode) async throws -> StreamInfo {
        let pageURL = Self.base.appending(path: episode.id)
        let page = try await ProviderHTTP.fetch(pageURL).body
        guard let embedPath = Self.embedPath(in: page, mode: mode),
              let embedURL = URL(string: embedPath, relativeTo: Self.base)?.absoluteURL
        else { throw ProviderError.noSources(mode) }
        let embed = try await ProviderHTTP.fetch(embedURL, referer: pageURL.absoluteString).body
        let sources = Self.parseVideoSources(embed)
        guard !sources.isEmpty else { throw ProviderError.badResponse("AnimeGG") }

        // the preferred quality (or the best), then the rest as fallbacks
        let preferred = UserDefaults.standard.integer(forKey: Prefs.preferredQuality)
        let ordered = sources.sorted { a, b in
            let fitA = preferred == 0 || a.height <= preferred, fitB = preferred == 0 || b.height <= preferred
            return fitA != fitB ? fitA : a.height > b.height
        }
        var streams = ordered.map { source in
            StreamInfo(master: source.url, variants: [StreamVariant(height: source.height, width: 0, bandwidth: 0, url: source.url)],
                       referer: embedURL.absoluteString, subtitles: [], malID: nil, source: .animegg,
                       server: "AnimeGG \(source.height)p")
        }
        var best = streams.removeFirst()
        best.fallbacks = streams
        return best
    }

    private static func siteSlug(of anime: Anime) -> String? {
        anime.id.hasPrefix("animegg:") ? String(anime.id.dropFirst("animegg:".count)) : nil
    }

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseSearchResults(_ html: String) -> [Anime] {
        var seen = Set<String>()
        var results: [Anime] = []
        for chunk in html.components(separatedBy: "<a href=\"/series/").dropFirst() {
            guard let slug = chunk.captures(#"^([^"/?#]+)""#)?.first, seen.insert(slug).inserted,
                  let title = chunk.captures(#"<h2>\s*([^<]+?)\s*</h2>"#)?.first?.htmlDecoded
            else { continue }
            let cover = chunk.captures(#"<img src="([^"]+)""#)?.first.flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            let alternates = (chunk.captures(#"Alt Titles\s*:\s*([^<]*)<"#)?.first ?? "")
                .split(separator: ";").map { String($0).htmlDecoded.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != title }
            results.append(Anime(id: "animegg:" + slug, title: title, source: .animegg, path: slug,
                                 poster: cover, altTitles: alternates))
        }
        return results
    }

    static func parseEpisodes(_ html: String) -> [Episode] {
        var seen = Set<String>()
        var episodes: [Episode] = []
        for match in html.allCaptures(#"<a href="/([^"]+-episode-([0-9]+(?:\.[0-9]+)?))" class="anm_det_pop""#, options: []) {
            guard seen.insert(match[0]).inserted else { continue }
            episodes.append(Episode(id: match[0], number: match[1], source: .animegg))
        }
        return episodes.sorted { $0.sortKey < $1.sortKey }
    }

    /// The embed for `mode`: the subbed or dubbed pane's iframe.
    static func embedPath(in html: String, mode: AudioMode) -> String? {
        let pane = mode == .dub ? "dubbed" : "subbed"
        return html.captures(#"id=""# + pane + #"-Animegg"[^>]*>\s*<iframe src="([^"]+)""#)?.first
    }

    /// The MP4s the embed lists, best first.
    static func parseVideoSources(_ html: String) -> [(url: URL, height: Int)] {
        html.allCaptures(#"file:\s*"([^"]+)",\s*label:\s*"([0-9]+)p""#, options: [])
            .compactMap { match -> (url: URL, height: Int)? in
                guard let url = URL(string: match[0], relativeTo: base)?.absoluteURL, let height = Int(match[1]) else { return nil }
                return (url, height)
            }
            .sorted { $0.height > $1.height }
    }
}
