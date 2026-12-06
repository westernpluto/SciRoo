import Foundation

nonisolated enum ProviderError: LocalizedError, Equatable, Sendable {
    case cloudflare, http(Int), network(String), noSources(AudioMode), badResponse(String), notReleased

    var errorDescription: String? {
        switch self {
        case .cloudflare: "Blocked by Cloudflare. Verify in the browser, or try again later or on another network."
        case .http(let code): "Request failed (HTTP \(code))."
        case .network(let msg): "Connection error: \(msg)."
        case .noSources(let mode): "No \(mode.rawValue) sources found for this episode."
        case .badResponse(let what): "Unexpected response from \(what). The site may have changed — check ani-cli for an update."
        case .notReleased: "This episode isn't available yet."
        }
    }
}

/// Swift port of the SCRAPING section of ani-cli 5.1.x (hianime.at).
/// Network calls are `@concurrent`, so page parsing never runs on the main actor.
nonisolated struct HiAnime: Sendable {
    static let shared = HiAnime()
    /// Used by the scraper and by AVPlayer for the video stream (one consistent browser identity).
    static let userAgent = SafariHTTPClient.userAgent
    static let base = URL(string: "https://hianime.at")!

    var base: URL { Self.base }
    private var client: SafariHTTPClient { .shared }

    // hianime_curl
    @concurrent
    func get(_ url: URL, referer: String? = nil) async throws -> String {
        let (body, code) = try await client.fetch(url, referer: referer)
        if body.range(of: "<title>Just a moment", options: .caseInsensitive) != nil {
            throw ProviderError.cloudflare
        }
        guard (200..<300).contains(code) else { throw ProviderError.http(code) }
        return body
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

        // like ani-cli, only the ZokoAnime embed is understood
        guard let embedURL = Self.embedURL(fromServers: servers, mode: mode),
              let host = embedURL.host()
        else { throw ProviderError.noSources(mode) }

        // the stream host wants the embed site as referer
        let port = embedURL.port.map { ":\($0)" } ?? ""
        let referer = "\(embedURL.scheme ?? "https")://\(host)\(port)/"
        // the embed url carries the mal id, which ani-skip uses
        let malID = embedURL.absoluteString.captures(#"/mal/([0-9]+)/"#)?.first.flatMap { Int($0) }

        let embedPage = try await get(embedURL)
        guard let config = Self.parseEmbedPage(embedPage, relativeTo: embedURL) else {
            throw ProviderError.badResponse("the embed player")
        }

        // quality variants are listed (often relatively) in the master playlist
        let playlist = try await get(config.master, referer: referer)
        var variants = HLSMasterPlaylist.parse(playlist, baseURL: config.master).variants
        if variants.isEmpty {
            guard playlist.contains("#EXTINF") else { throw ProviderError.badResponse("the stream host") }
            // a plain media playlist: a single quality
            variants = [StreamVariant(height: 0, width: 0, bandwidth: 0, url: config.master)]
        }

        return StreamInfo(master: config.master, variants: variants, referer: referer,
                          subtitles: config.subtitles, malID: malID)
    }

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseSearchResults(_ html: String) -> [Anime] {
        var page = html
        // the top-10 sidebar repeats the result markup; cut it off
        if let sidebar = page.range(of: "id=\"main-sidebar\"") {
            page = String(page[..<sidebar.lowerBound])
        }
        let pattern = #"<h3 class="film-name">\s*<a href="[^"]*/([^"/]*)"\s*title="([^"]*)""#
        var seen = Set<String>()
        return page.components(separatedBy: "<div class=\"film-detail\">").dropFirst().compactMap { chunk in
            guard let c = chunk.captures(pattern), seen.insert(c[0]).inserted else { return nil }
            return Anime(id: c[0], title: c[1].htmlDecoded)
        }
    }

    static func parseEpisodes(_ page: String, slug: String) -> [Episode] {
        let escapedSlug = NSRegularExpression.escapedPattern(for: slug)
        // ids from older providers have the same shape, so check the slug in the episode links too
        let pattern = #"data-number="([^"]*)".*data-id="([0-9]+)".*/watch/"# + escapedSlug + #"[?]ep="#
        var seen = Set<String>()
        let episodes: [Episode] = page.replacingOccurrences(of: "\\", with: "")
            .components(separatedBy: "ep-item")
            .compactMap { chunk in
                guard let c = chunk.captures(pattern), seen.insert(c[1]).inserted else { return nil }
                return Episode(id: c[1], number: c[0])
            }
        return episodes.sorted { $0.sortKey < $1.sortKey }
    }

    /// Picks the ZokoAnime server for `mode` and decodes its base64 `data-hash` into the embed URL.
    static func embedURL(fromServers servers: String, mode: AudioMode) -> URL? {
        let unescaped = servers.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\/", with: "/")
        guard let server = unescaped.components(separatedBy: "server-item").first(where: {
                  $0.contains("data-type=\"\(mode.rawValue)\"") && $0.contains("data-server-name=\"ZokoAnime\"")
              }),
              let hash = server.captures(#"data-hash="([^"]*)""#)?.first,
              let embedData = Obfuscation.base64Decode(hash)
        else { return nil }
        let string = String(decoding: embedData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: string), url.host() != nil else { return nil }
        return url
    }

    nonisolated struct EmbedConfig: Sendable, Equatable {
        let master: URL
        let subtitles: [SubtitleTrack]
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
            return EmbedConfig(master: master, subtitles: tracks)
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
        return EmbedConfig(master: master, subtitles: tracks)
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
