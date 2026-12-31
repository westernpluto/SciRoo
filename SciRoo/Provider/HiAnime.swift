import Foundation

nonisolated enum ProviderError: LocalizedError, Equatable, Sendable {
    case cloudflare, http(Int), network(String), noSources(AudioMode), badResponse(String), notReleased
    /// A source that doesn't have the show or the episode (when switching to it by hand).
    case unavailable(String)
    /// AniList asked for fewer requests: it answers again within a minute.
    case busy(String)

    var errorDescription: String? {
        switch self {
        case .cloudflare: "Blocked by Cloudflare. Verify in the browser, or try again later or on another network."
        case .http(let code): "Request failed (HTTP \(code))."
        case .network(let msg): "Connection error: \(msg.hasSuffix(".") || msg.hasSuffix("…") ? msg : msg + ".")"
        case .noSources(let mode): mode == .sub ? "No source has this episode subbed." : "No source has this episode dubbed."
        case .badResponse(let what): "Unexpected response from \(what). The site may have changed."
        case .notReleased: "This episode isn't available yet."
        case .unavailable(let message): message
        case .busy(let what): "\(what) is getting a lot of requests. This loads by itself in under a minute."
        }
    }
}

/// Swift port of the SCRAPING section of ani-cli 5.1.x (hianime.at, now served from hianime.fm).
/// Network calls are `@concurrent`, so page parsing never runs on the main actor.
nonisolated struct HiAnime: Sendable {
    static let shared = HiAnime()
    /// Used by the scraper and by AVPlayer for the video stream (one consistent browser identity).
    static let userAgent = SafariHTTPClient.userAgent
    /// The site's current origin; follows domain moves (see `SiteAddress`).
    static var base: URL { SiteAddress.current(for: .hianime) }

    /// Embed servers whose player page uses the `window.__P` format, in the order to try them.
    /// ZokoStream is ZokoAnime's backup (`?s=backup`) and also lists a fallback master playlist.
    static let supportedServers = ["ZokoAnime", "ZokoStream"]

    var base: URL { Self.base }

    // hianime_curl
    @concurrent
    func get(_ url: URL, referer: String? = nil) async throws -> String {
        try await fetch(url, referer: referer).body
    }

    /// Like `get`, plus the URL the response came from (relative playlist entries resolve against it).
    @concurrent
    func fetch(_ url: URL, referer: String? = nil) async throws -> (body: String, url: URL) {
        try await ProviderHTTP.fetch(url, referer: referer)
    }

    // hianime_search
    @concurrent
    func search(_ query: String) async throws -> [Anime] {
        let url = base.appending(path: "search").appending(queryItems: [URLQueryItem(name: "keyword", value: query)])
        let page = try await get(url)
        return Self.parseSearchResults(page)
    }

    // hianime_episodes
    @concurrent
    func episodes(for anime: Anime) async throws -> [Episode] {
        let numericID = anime.id.components(separatedBy: "-").last ?? anime.id
        let page = try await get(base.appending(path: "api/theme/episode/list/\(numericID)"))
        return Self.parseEpisodes(page, slug: anime.id)
    }

    // hianime_m3u8
    @concurrent
    func stream(for episode: Episode, mode: AudioMode) async throws -> StreamInfo {
        let serversURL = base.appending(path: "api/theme/episode/servers")
            .appending(queryItems: [URLQueryItem(name: "episodeId", value: episode.id)])
        let servers = try await get(serversURL)

        // like ani-cli, only the ZokoAnime player is understood; its ZokoStream twin is the fallback
        let embeds = Self.embedURLs(fromServers: servers, mode: mode)
        guard !embeds.isEmpty else { throw ProviderError.noSources(mode) }
        if let first = embeds.first { Self.rememberEmbedOrigin(of: first) }

        // the backup server starts too if the first is slow (an answer from the first still wins)
        let attempts: [@Sendable () async throws -> StreamInfo?] = embeds.map { url in
            { try await stream(fromEmbed: url, mode: mode) }
        }
        return try await firstEmbed(attempts, mode: mode)
    }

    /// The first embed (in order) that plays, hedged: see `Catalog.firstSuccess`.
    @concurrent
    private func firstEmbed(_ attempts: [@Sendable () async throws -> StreamInfo?], mode: AudioMode) async throws -> StreamInfo {
        let (found, errors) = await Catalog.firstSuccess(attempts, stagger: Self.embedHedgeDelay,
                                                         preferenceGrace: Catalog.preferenceGrace)
        try Task.checkCancellation()
        if let found { return found }
        if errors.contains(where: { ($0 as? ProviderError) == .cloudflare }) { throw ProviderError.cloudflare }
        throw errors.first(where: { !($0 is CancellationError) }) ?? ProviderError.noSources(mode)
    }

    /// An embed page plus its playlist usually answer within a second or two.
    static let embedHedgeDelay: Duration = .seconds(2.5)

    // MARK: The player by MAL id

    /// ZokoAnime, the player hianime embeds, keys its pages by MAL id and episode number
    /// (`/stream/mal/52991/1/sub`, with `?s=backup` for its twin), so any show with a known MAL id
    /// plays without hianime's own API. Checked on several shows on 2026-12-06; a missing episode
    /// has no `window.__P` and fails cleanly.
    @concurrent
    func stream(malID: Int, episode: Int, mode: AudioMode) async throws -> StreamInfo {
        let attempts: [@Sendable () async throws -> StreamInfo?] = Self.embedURLs(malID: malID, episode: episode, mode: mode).map { url in
            {
                var info = try await stream(fromEmbed: url, mode: mode)
                info.server = url.query()?.contains("backup") == true ? "ZokoStream" : "ZokoAnime"
                return info
            }
        }
        return try await firstEmbed(attempts, mode: mode)
    }

    static func embedURLs(malID: Int, episode: Int, mode: AudioMode) -> [URL] {
        let primary = embedOrigin.appending(path: "stream/mal/\(malID)/\(episode)/\(mode.rawValue)")
        return [primary, primary.appending(queryItems: [URLQueryItem(name: "s", value: "backup")])]
    }

    /// The player's address, as last seen in hianime's server list (it may move like the site).
    static var embedOrigin: URL {
        UserDefaults.standard.string(forKey: "embedOrigin").flatMap(SiteAddress.normalized)
            ?? URL(string: "https://zokoanime.video")!
    }

    static func rememberEmbedOrigin(of url: URL) {
        guard let origin = SiteAddress.normalized(url.absoluteString), let host = origin.host() else { return }
        UserDefaults.standard.set(origin.port.map { "\(host):\($0)" } ?? host, forKey: "embedOrigin")
    }

    /// Reads one embed player page and verifies its master playlist (or the backup playlist) loads.
    @concurrent
    private func stream(fromEmbed embedURL: URL, mode: AudioMode) async throws -> StreamInfo {
        guard let host = embedURL.host() else { throw ProviderError.badResponse("the server list") }

        // the stream host wants the embed site as referer
        let port = embedURL.port.map { ":\($0)" } ?? ""
        let referer = "\(embedURL.scheme ?? "https")://\(host)\(port)/"
        // the embed url carries the mal id, which ani-skip uses
        let malID = embedURL.absoluteString.captures(#"/mal/([0-9]+)/"#)?.first.flatMap { Int($0) }

        let embedPage = try await get(embedURL)
        guard let config = Self.parseEmbedPage(embedPage, relativeTo: embedURL) else {
            throw ProviderError.badResponse("the embed player")
        }

        var lastError: any Error = ProviderError.badResponse("the stream host")
        for candidate in [config.master] + [config.backup].compactMap({ $0 }) {
            do {
                // quality variants are listed (often relatively) in the master playlist
                let (playlist, finalURL) = try await fetch(candidate, referer: referer)
                let master = HLSMasterPlaylist.parse(playlist, baseURL: finalURL)
                // its declared audio only the other mode's: the embed's sub and dub are mixed up
                if AudioLanguage.contradicts(master.audio, mode: mode) { throw ProviderError.noSources(mode) }
                var variants = master.variants
                if variants.isEmpty {
                    guard playlist.contains("#EXTINF") else { throw ProviderError.badResponse("the stream host") }
                    // a plain media playlist: a single quality
                    variants = [StreamVariant(height: 0, width: 0, bandwidth: 0, url: finalURL)]
                }
                var info = StreamInfo(master: finalURL, variants: variants, referer: referer,
                                      subtitles: config.subtitles, malID: malID)
                info.audioTracks = master.audio
                return info
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseSearchResults(_ html: String) -> [Anime] {
        var page = html
        // the top-10 sidebar repeats the result markup; cut it off
        if let sidebar = page.range(of: "id=\"main-sidebar\"") {
            page = String(page[..<sidebar.lowerBound])
        }
        let pattern = #"<h3 class="film-name">\s*<a href="[^"]*/([^"/]*)"\s*title="([^"]*)""#
        // posters sit in each card's `film-poster`, before its `film-detail`
        let posters = Dictionary(parseItems(page).compactMap { item in item.anime.poster.map { (item.id, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return page.components(separatedBy: "<div class=\"film-detail\">").dropFirst().compactMap { chunk in
            guard let c = chunk.captures(pattern), seen.insert(c[0]).inserted else { return nil }
            let title = c[1].htmlDecoded
            // the romanized Japanese name, which other sources list too
            let jname = chunk.captures(#"data-jname="([^"]*)""#)?.first?.htmlDecoded
            return Anime(id: c[0], title: title, poster: posters[c[0]],
                         altTitles: jname.flatMap { $0.isEmpty || $0 == title ? nil : [$0] } ?? [])
        }
    }

    /// Each `ep-item`'s `data-number` and `data-id`, in order; ids from older providers have the
    /// same shape, so the episode's link must also name this show. A literal scan, not a regex:
    /// One Piece's list is over a megabyte (a backtracking regex took ~100 ms on it).
    static func parseEpisodes(_ page: String, slug: String) -> [Episode] {
        // the list comes as JSON-escaped HTML: dropping the backslashes is all this scan needs
        let scanner = ByteScanner(bytes: page.utf8.filter { $0 != UInt8(ascii: "\\") })
        let starts = scanner.all(Array("ep-item".utf8))
        let link = Array("/watch/\(slug)?ep=".utf8)
        var seen = Set<String>()
        var episodes: [Episode] = []
        episodes.reserveCapacity(starts.count)
        for (index, start) in starts.enumerated() {
            let chunk = start..<(index + 1 < starts.count ? starts[index + 1] : scanner.count)
            guard let number = scanner.attribute("data-number", in: chunk),
                  let id = scanner.attribute("data-id", in: number.end..<chunk.upperBound),
                  !id.value.isEmpty, id.value.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  scanner.find(link, in: id.end..<chunk.upperBound) != nil,
                  seen.insert(id.value).inserted
            else { continue }
            episodes.append(Episode(id: id.value, number: number.value))
        }
        return episodes.sorted { $0.sortKey < $1.sortKey }
    }

    /// The ZokoAnime server for `mode`, its base64 `data-hash` decoded into the embed URL.
    static func embedURL(fromServers servers: String, mode: AudioMode) -> URL? {
        embedURLs(fromServers: servers, mode: mode).first
    }

    /// Embed URLs of every supported server for `mode`, in `supportedServers` order, without duplicates.
    static func embedURLs(fromServers servers: String, mode: AudioMode) -> [URL] {
        let unescaped = servers.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\/", with: "/")
        let items = unescaped.components(separatedBy: "server-item").dropFirst()
            .filter { $0.contains("data-type=\"\(mode.rawValue)\"") }
        var urls: [URL] = []
        for name in supportedServers {
            for item in items where item.contains("data-server-name=\"\(name)\"") {
                guard let hash = item.captures(#"data-hash="([^"]*)""#)?.first,
                      let data = Obfuscation.base64Decode(hash)
                else { continue }
                let string = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: string), url.host() != nil, !urls.contains(url) { urls.append(url) }
            }
        }
        return urls
    }

    nonisolated struct EmbedConfig: Sendable, Equatable {
        let master: URL
        let subtitles: [SubtitleTrack]
        /// Fallback master playlist (`backup_src`), usually on the embed host.
        var backup: URL? = nil
    }

    /// Extracts `window.__P`, deobfuscates it and reads the HLS source and subtitle tracks.
    static func parseEmbedPage(_ html: String, relativeTo embedURL: URL? = nil) -> EmbedConfig? {
        guard let blob = html.captures(#"window\.__P\s*=\s*"([^"]*)""#)?.first,
              let json = Obfuscation.deobfuscate(blob)
        else { return nil }
        return parseEmbedConfig(json, relativeTo: embedURL)
    }

    static func parseEmbedConfig(_ json: String, relativeTo base: URL? = nil) -> EmbedConfig? {
        func resolve(_ string: String) -> URL? {
            let cleaned = string.replacingOccurrences(of: #"\/"#, with: "/")
            return URL(string: cleaned, relativeTo: base)?.absoluteURL
        }

        // Prefer a real JSON walk (robust to key order and escaping) …
        if let data = json.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let src = firstString(in: object, forKey: "src", where: { $0.contains(".m3u8") }),
           let master = resolve(src) {
            let tracks = subtitleTracks(in: object, resolve: resolve)
            let backup = firstString(in: object, forKey: "backup_src", where: { $0.contains(".m3u8") })
                .flatMap(resolve).flatMap { url -> URL? in url == master ? nil : url }
            return EmbedConfig(master: master, subtitles: tracks, backup: backup)
        }

        // … and fall back to ani-cli's regexes for almost-JSON.
        let flat = json.replacingOccurrences(of: #"\/"#, with: "/")
        guard let src = flat.captures(#""src"\s*:\s*"([^"]*\.m3u8[^"]*)""#)?.first,
              let master = resolve(src)
        else { return nil }
        var tracks: [SubtitleTrack] = []
        if let list = flat.captures(#""subtitles"\s*:\s*\[(.*?)\]"#)?.first {
            for entry in list.components(separatedBy: "},{") {
                guard let s = entry.captures(#""src"\s*:\s*"([^"]*)""#)?.first, let url = resolve(s) else { continue }
                let label = entry.captures(#""(?:label|lang|language)"\s*:\s*"([^"]*)""#)?.first ?? "Subtitles"
                tracks.append(SubtitleTrack(label: label, url: url, isDefault: entry.contains(#""default":true"#)))
            }
        }
        let backup = flat.captures(#""backup_src"\s*:\s*"([^"]*\.m3u8[^"]*)""#)?.first.flatMap(resolve)
        return EmbedConfig(master: master, subtitles: tracks, backup: backup == master ? nil : backup)
    }

    private static func firstString(in object: Any, forKey key: String, where predicate: (String) -> Bool) -> String? {
        if let dictionary = object as? [String: Any] {
            if let value = dictionary[key] as? String, predicate(value) { return value }
            for value in dictionary.values {
                if let found = firstString(in: value, forKey: key, where: predicate) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = firstString(in: value, forKey: key, where: predicate) { return found }
            }
        }
        return nil
    }

    private static func subtitleTracks(in object: Any, resolve: (String) -> URL?) -> [SubtitleTrack] {
        if let dictionary = object as? [String: Any] {
            for key in ["subtitles", "tracks", "captions"] {
                guard let list = dictionary[key] as? [[String: Any]] else { continue }
                let tracks: [SubtitleTrack] = list.compactMap { entry in
                    let source = (entry["src"] ?? entry["file"] ?? entry["url"]) as? String
                    guard let source, let url = resolve(source) else { return nil }
                    if let kind = entry["kind"] as? String, kind == "thumbnails" { return nil }
                    if url.pathExtension.lowercased() == "jpg" || url.pathExtension.lowercased() == "png" { return nil }
                    let label = (entry["label"] ?? entry["lang"] ?? entry["language"] ?? entry["srclang"]) as? String
                    let isDefault = (entry["default"] as? Bool) ?? ((entry["default"] as? NSNumber)?.boolValue ?? false)
                    return SubtitleTrack(label: label ?? "Subtitles", url: url, isDefault: isDefault)
                }
                if !tracks.isEmpty { return tracks }
            }
            for value in dictionary.values {
                let found = subtitleTracks(in: value, resolve: resolve)
                if !found.isEmpty { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                let found = subtitleTracks(in: value, resolve: resolve)
                if !found.isEmpty { return found }
            }
        }
        return []
    }
}
