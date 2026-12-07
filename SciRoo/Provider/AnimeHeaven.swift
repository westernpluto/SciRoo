import Foundation

/// AnimeHeaven (animeheaven.me): English-subtitled episodes as direct MP4 files (the subtitles
/// are burned in; there are no dubs). Plain HTML throughout, checked on 2026-12-07:
///
/// - search: `search.php?s=…` → `<a href='anime.php?<id>' class='c'>Title</a>` with a cover image
/// - show: `anime.php?<id>` → title, romaji title, and one link per episode whose `id` is the
///   episode's key (`<a class='c' id ="<key>" onclick='gatea("<key>")' …>…watch2…>12<`)
/// - stream: `gate.php`, which reads the episode from a `key` cookie (what the site's `gatea()`
///   sets) and lists the video's mirrors as `<source src='https://cu.animeheaven.me/video.mp4?<key>&…'>`
nonisolated struct AnimeHeaven: Sendable {
    static let shared = AnimeHeaven()
    static var base: URL { SiteAddress.current(for: .animeheaven) }

    @concurrent
    func search(_ query: String) async throws -> [Anime] {
        let url = Self.base.appending(path: "search.php").appending(queryItems: [URLQueryItem(name: "s", value: query)])
        return Self.parseSearchResults(try await ProviderHTTP.fetch(url).body)
    }

    @concurrent
    func episodes(for anime: Anime) async throws -> [Episode] {
        guard let id = anime.path ?? Self.siteID(of: anime) else { throw ProviderError.badResponse("AnimeHeaven") }
        return Self.parseEpisodes(try await ProviderHTTP.fetch(Self.showURL(id)).body)
    }

    @concurrent
    func stream(for episode: Episode, mode: AudioMode) async throws -> StreamInfo {
        guard mode == .sub else { throw ProviderError.noSources(mode) }
        let page = try await ProviderHTTP.fetch(Self.base.appending(path: "gate.php"), referer: Self.base.absoluteString,
                                                cookies: ["key": episode.id]).body
        let mirrors = Self.parseVideoSources(page, key: episode.id)
        guard !mirrors.isEmpty else { throw ProviderError.badResponse("AnimeHeaven") }
        let referer = Self.base.absoluteString + "/"
        var streams = mirrors.map { url in
            StreamInfo(master: url, variants: [StreamVariant(height: 0, width: 0, bandwidth: 0, url: url)],
                       referer: referer, subtitles: [], malID: nil, source: .animeheaven,
                       server: url.host().map { "AnimeHeaven (\($0.components(separatedBy: ".").first ?? $0))" })
        }
        var best = streams.removeFirst()
        best.fallbacks = streams
        return best
    }

    static func showURL(_ id: String) -> URL {
        URL(string: base.absoluteString + "/anime.php?" + id) ?? base
    }

    private static func siteID(of anime: Anime) -> String? {
        anime.id.hasPrefix("animeheaven:") ? String(anime.id.dropFirst("animeheaven:".count)) : nil
    }

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseSearchResults(_ html: String) -> [Anime] {
        var seen = Set<String>()
        var results: [Anime] = []
        for chunk in html.components(separatedBy: "<div class='similarimg'>").dropFirst() {
            guard let link = chunk.captures(#"<a href='anime\.php\?([a-z0-9]+)' class='c'>\s*([^<]+?)\s*</a>"#),
                  seen.insert(link[0]).inserted
            else { continue }
            let cover = chunk.captures(#"<img class='coverimg' src='([^']+)'"#)?.first
                .flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            results.append(Anime(id: "animeheaven:" + link[0], title: link[1].htmlDecoded, source: .animeheaven,
                                 path: link[0], poster: cover))
        }
        return results
    }

    static func parseEpisodes(_ html: String) -> [Episode] {
        var seen = Set<String>()
        var episodes: [Episode] = []
        for match in html.allCaptures(#"<a class='c' id\s*=\s*"([0-9a-f]+)"[^>]*>.*?watch2[^>]*>\s*([0-9]+(?:\.[0-9]+)?)\s*<"#) {
            guard seen.insert(match[0]).inserted else { continue }
            episodes.append(Episode(id: match[0], number: match[1], source: .animeheaven))
        }
        return episodes.sorted { $0.sortKey < $1.sortKey }
    }

    /// Mirrors of this episode's MP4 (the page also embeds a preview of another one), plain
    /// mirrors before the `&error` fallbacks.
    static func parseVideoSources(_ html: String, key: String) -> [URL] {
        var urls: [URL] = []
        for match in html.allCaptures(#"<source src='([^']+)'"#) {
            let src = match[0].htmlDecoded
            guard src.contains(key), let url = URL(string: src), !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls.filter { !$0.absoluteString.contains("&error") } + urls.filter { $0.absoluteString.contains("&error") }
    }
}
