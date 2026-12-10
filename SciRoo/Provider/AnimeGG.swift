import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLRequest on Linux
#endif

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

        // the files asked together (a quality's link can be gone: HTTP 404), then in order: the
        // preferred quality (or the best) of those that answered, the rest as fallbacks
        let statuses = await Self.statuses(of: sources.map(\.url), referer: embedURL.absoluteString)
        let ordered = Self.ordered(sources, statuses: statuses,
                                   preferred: UserDefaults.standard.integer(forKey: Prefs.preferredQuality))
        guard !ordered.isEmpty else { throw ProviderError.noSources(mode) }
        var streams = ordered.map { source in
            StreamInfo(master: source.url, variants: [StreamVariant(height: source.height, width: 0, bandwidth: 0, url: source.url)],
                       referer: embedURL.absoluteString, subtitles: [], malID: nil, source: .animegg,
                       server: "AnimeGG \(source.height)p")
        }
        var best = streams.removeFirst()
        best.fallbacks = streams
        return best
    }

    /// Each file's HTTP status for its first two bytes (nil: no answer in a few seconds).
    @concurrent
    private static func statuses(of urls: [URL], referer: String) async -> [URL: Int] {
        await withTaskGroup(of: (URL, Int?).self) { group in
            for url in urls {
                group.addTask {
                    var request = URLRequest(url: url, timeoutInterval: 3)
                    request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
                    request.setValue(referer, forHTTPHeaderField: "Referer")
                    request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
                    let response = try? await SafariHTTPClient.shared.session.data(for: request).1
                    return (url, (response as? HTTPURLResponse)?.statusCode)
                }
            }
            var found: [URL: Int] = [:]
            for await (url, status) in group { if let status { found[url] = status } }
            return found
        }
    }

    /// The files to try, in order: those that answered, then those that didn't in time (a slow
    /// host, kept as fallbacks); each group by quality, the preferred one (or the best) first. A
    /// file whose host said it's gone (4xx) isn't tried at all.
    static func ordered(_ sources: [(url: URL, height: Int)], statuses: [URL: Int],
                        preferred: Int) -> [(url: URL, height: Int)] {
        func answered(_ source: (url: URL, height: Int)) -> Bool { statuses[source.url] != nil }
        func fits(_ source: (url: URL, height: Int)) -> Bool { preferred == 0 || source.height <= preferred }
        return sources
            .filter { statuses[$0.url].map { !(400..<500).contains($0) } ?? true }
            .sorted { a, b in
                if answered(a) != answered(b) { return answered(a) }
                if fits(a) != fits(b) { return fits(a) }
                return a.height > b.height
            }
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
