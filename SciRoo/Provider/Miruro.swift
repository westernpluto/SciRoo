import Foundation

/// Swift port of the SCRAPING section of ani-cli 5.2.x (Miruro), the provider ani-cli uses now.
///
/// Miruro is a SvelteKit site: search results and episode sources are inlined in the page as a
/// JavaScript object literal. ani-cli picks them apart with sed; here `JSLiteral` parses them,
/// which doesn't depend on key order or line breaks. The shape it relies on is the one ani-cli's
/// expressions match:
///
/// - search: `items:[{id:"…",external_ids:{anilist:["…"],mal:["…"]},title:{english:"…",romaji:"…"}…}],entityItems:`
/// - episodes: `number:12` / `.number=12` on `/watch/<id>/x?ep=1`
/// - media: `tracks:[{track:"sub"|"ssub"|"dub", … {provider:"…", subtitles:…, … {server:"…",
///   …Referer:"…",Origin:"…", streams:[{url:"…",format:"hls",quality:"…"}]}}]}],config:`
nonisolated struct Miruro: Sendable {
    static let shared = Miruro()
    static var base: URL { SiteAddress.current(for: .miruro) }

    // miruro_search
    @concurrent
    func search(_ query: String) async throws -> [Anime] {
        let url = Self.base.appending(path: "search").appending(queryItems: [URLQueryItem(name: "q", value: query)])
        let page = try await ProviderHTTP.fetch(url).body
        let results = Self.parseSearchResults(page)
        for anime in results { if let path = anime.path { PathCache.shared.set(path, for: anime.id) } }
        return results
    }

    // miruro_episodes
    @concurrent
    func episodes(for anime: Anime) async throws -> [Episode] {
        let page = try await watchPage(for: anime, episode: "1", requireEpisodes: true)
        return Self.parseEpisodes(page.body)
    }

    // miruro_media + select_quality
    @concurrent
    func stream(for episode: Episode, of anime: Anime, mode: AudioMode) async throws -> StreamInfo {
        let page = try await watchPage(for: anime, episode: episode.number, requireEpisodes: false)
        let candidates = Self.parseSources(page.body, mode: mode, pageURL: page.url, malID: anime.malID)
        guard !candidates.isEmpty else { throw ProviderError.noSources(mode) }

        // ani-cli fetches every playlist and keeps the best quality; do the same, in parallel,
        // but don't let one slow server hold playback up: shortly after the first one answers,
        // go with whatever has answered by then.
        let servers = Array(candidates.prefix(12))
        let checked = await withTaskGroup(of: (Int, Result<StreamInfo, any Error>).self) { group in
            for (index, candidate) in servers.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await Self.verify(candidate, mode: mode)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var results: [(Int, Result<StreamInfo, any Error>)] = []
            var graceStarted = false
            while let (index, result) = await group.next() {
                if index < 0 { break } // the grace period is over
                results.append((index, result))
                if results.count == servers.count { break }
                if case .success = result, !graceStarted {
                    graceStarted = true
                    group.addTask {
                        try? await Task.sleep(for: Self.serverGrace)
                        return (-1, .failure(CancellationError()))
                    }
                }
            }
            group.cancelAll() // servers still answering, and the timer
            return results.sorted { $0.0 < $1.0 }
        }
        try Task.checkCancellation()

        let working = checked.compactMap { try? $0.1.get() }
        let ranked = Self.rank(working, mode: mode)
        guard var best = ranked.first else {
            let errors: [any Error] = checked.compactMap { entry -> (any Error)? in
                if case .failure(let error) = entry.1 { return error }
                return nil
            }
            if errors.contains(where: { ($0 as? ProviderError) == .cloudflare }) { throw ProviderError.cloudflare }
            throw errors.first ?? ProviderError.noSources(mode)
        }
        // every server's subtitles, those that were too slow to be checked included
        let offers = Self.subtitleOffers(candidates)
        best.otherSubtitles = offers
        best.fallbacks = ranked.dropFirst().map { server in
            var server = server
            server.otherSubtitles = offers
            return server
        }
        return best
    }

    /// The episode's subtitles as each server lists them, from its page alone (no server asked):
    /// for an episode playing from another source.
    @concurrent
    func subtitleOffers(for episode: Episode, of anime: Anime, mode: AudioMode) async throws -> [SubtitleOffer] {
        let page = try await watchPage(for: anime, episode: episode.number, requireEpisodes: false)
        return Self.subtitleOffers(Self.parseSources(page.body, mode: mode, pageURL: page.url, malID: anime.malID))
    }

    /// Each different list of tracks once (a provider's servers share theirs).
    static func subtitleOffers(_ servers: [StreamInfo]) -> [SubtitleOffer] {
        var seen = Set<[URL]>()
        return servers.filter { !$0.subtitles.isEmpty && seen.insert($0.subtitles.map(\.url)).inserted }
            .map { SubtitleOffer(tracks: $0.subtitles, headers: $0.httpHeaders) }
    }

    /// The servers that answered, best first: for Sub, a copy made for it (its audio inside the
    /// video, or Japanese only) before a dub's copy that carries a Japanese track too (whose
    /// separate track can glitch, and whose subtitles are often the dub's signs); then by
    /// quality, then in the page's order.
    static func rank(_ working: [StreamInfo], mode: AudioMode) -> [StreamInfo] {
        func dubCopy(_ info: StreamInfo) -> Bool {
            mode == .sub && info.audioTracks.contains { AudioLanguage.spoken($0) == .english }
        }
        return working.enumerated().sorted { a, b in
            if dubCopy(a.element) != dubCopy(b.element) { return !dubCopy(a.element) }
            let (ha, hb) = (a.element.variants.first?.height ?? 0, b.element.variants.first?.height ?? 0)
            return ha != hb ? ha > hb : a.offset < b.offset
        }.map(\.element)
    }

    /// How long the other servers get once one has answered.
    static let serverGrace: Duration = .milliseconds(1500)

    /// Loads the playlist (with the server's Referer/Origin) to make sure the server answers,
    /// and reads its quality variants. Direct files (mp4) are taken as they are. A server whose
    /// declared audio is only the other mode's (English only, offered as Sub) is turned away.
    @concurrent
    private static func verify(_ candidate: StreamInfo, mode: AudioMode) async throws -> StreamInfo {
        guard candidate.variants.isEmpty else { return candidate }
        let headers = candidate.origin.map { ["Origin": $0] } ?? [:]
        let (playlist, finalURL) = try await ProviderHTTP.fetch(candidate.master, referer: candidate.referer, headers: headers)
        guard playlist.contains("#EXTM3U") else { throw ProviderError.badResponse("the stream host") }
        let master = HLSMasterPlaylist.parse(playlist, baseURL: finalURL)
        if AudioLanguage.contradicts(master.audio, mode: mode) { throw ProviderError.noSources(mode) }
        var variants = master.variants
        if variants.isEmpty {
            guard playlist.contains("#EXTINF") else { throw ProviderError.badResponse("the stream host") }
            variants = [StreamVariant(height: 0, width: 0, bandwidth: 0, url: finalURL)]
        }
        var verified = StreamInfo(master: finalURL, variants: variants, referer: candidate.referer,
                                  subtitles: candidate.subtitles, malID: candidate.malID,
                                  origin: candidate.origin, source: candidate.source, server: candidate.server)
        verified.audioTracks = master.audio
        return verified
    }

    /// `/watch/<id>/x?ep=N`. Miruro's ids can change, so when the stored one stops working the
    /// show is looked up again by title and matched on its AniList id (ani-cli's history does this).
    @concurrent
    private func watchPage(for anime: Anime, episode: String, requireEpisodes: Bool) async throws -> (body: String, url: URL) {
        let known = PathCache.shared.path(for: anime.id) ?? anime.path
        var lastPage: (body: String, url: URL)?
        if let known {
            do {
                let page = try await ProviderHTTP.fetch(Self.watchURL(path: known, episode: episode))
                if !requireEpisodes || !Self.parseEpisodes(page.body).isEmpty { return page }
                lastPage = page
            } catch ProviderError.http(let code) where code == 404 || code == 410 {
                // stale id: resolve below
            }
        }
        let matches = try await search(anime.title)
        let match = matches.first(where: { $0.id == anime.id })
            ?? matches.first(where: { $0.title.caseInsensitiveCompare(anime.title) == .orderedSame })
        guard let path = match?.path, path != known else {
            // same id again: the show really has no episodes listed yet
            if let lastPage { return lastPage }
            throw ProviderError.badResponse("Miruro (the show wasn't found again)")
        }
        PathCache.shared.set(path, for: anime.id)
        return try await ProviderHTTP.fetch(Self.watchURL(path: path, episode: episode))
    }

    static func watchURL(path: String, episode: String) -> URL {
        base.appending(path: "watch/\(path)/x").appending(queryItems: [URLQueryItem(name: "ep", value: episode)])
    }

    // MARK: - Parsing (pure functions, covered by unit tests)

    static func parseSearchResults(_ page: String) -> [Anime] {
        // ani-cli takes the `items:[…]` that ends at `],entityItems:`; fall back to the last list.
        let lists = JSLiteral.values(after: "items:", in: page).filter { $0.value.array != nil }
        let chosen = lists.first(where: { list in
            list.following.drop(while: { $0 == " " }).hasPrefix(",entityItems:")
        }) ?? lists.last
        guard let items = chosen?.value.array else { return [] }

        var seen = Set<String>()
        return items.compactMap { item -> Anime? in
            guard let miruroID = item["id"]?.string, !miruroID.isEmpty else { return nil }
            let ids = item["external_ids"]
            let anilist = ids?["anilist"].flatMap { $0.array?.first?.string ?? $0.string }
            let mal = ids?["mal"].flatMap { $0.array?.first?.string ?? $0.string }.flatMap { Int($0) }
            let titles = item["title"]
            let english = titles?["english"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            let romaji = titles?["romaji"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let title = [english, romaji, titles?.string].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            let id = "miruro:" + (anilist ?? miruroID)
            guard seen.insert(id).inserted else { return nil }
            // English and romaji names, to match the show on other sources
            var others: [String] = []
            for name in [english, romaji].compactMap({ $0?.htmlDecoded })
            where !name.isEmpty && name != title.htmlDecoded && !others.contains(name) {
                others.append(name)
            }
            return Anime(id: id, title: title.htmlDecoded, source: .miruro, path: miruroID, malID: mal,
                         poster: posterURL(in: item), altTitles: others)
        }
    }

    /// Cover art under the names AniList-style listings use.
    private static func posterURL(in item: JSValue) -> URL? {
        let candidates: [String?] = [
            item["coverImage"]?["extraLarge"]?.string, item["coverImage"]?["large"]?.string,
            item["cover"]?["large"]?.string, item["poster"]?.string, item["cover"]?.string,
            item["image"]?.string, item["thumbnail"]?.string,
        ]
        return candidates.lazy.compactMap { $0 }.compactMap { URL(string: $0) }
            .first { $0.scheme == "https" || $0.scheme == "http" }
    }

    static func parseEpisodes(_ page: String) -> [Episode] {
        let numbers = page.allCaptures(#"(?:[,{;]number:|\.number=)([0-9]+(?:\.[0-9]+)?)(?![0-9.])"#, options: [])
            .compactMap(\.first)
        var seen = Set<Double>()
        var unique: [(value: Double, text: String)] = []
        for text in numbers {
            guard let value = Double(text), seen.insert(value).inserted else { continue }
            unique.append((value, text))
        }
        return unique.sorted { $0.value < $1.value }.map { Episode(id: $0.text, number: $0.text, source: .miruro) }
    }

    /// Every server for `mode`, in page order, as unverified `StreamInfo`s (HLS ones without variants).
    static func parseSources(_ page: String, mode: AudioMode, pageURL: URL? = nil, malID: Int? = nil) -> [StreamInfo] {
        // ani-cli reads the `tracks:[…]` that ends at `],config:`; fall back to the last list
        let lists = JSLiteral.values(after: "tracks:", in: page).filter { $0.value.array != nil }
        guard let chosen = lists.first(where: { list in
                  list.following.drop(while: { $0 == " " }).hasPrefix(",config:")
              }) ?? lists.last,
              let tracks = chosen.value.array
        else { return [] }
        // devalue hoists shared values (`a[0]={…}`) above the data that refers to them
        let hoisted = String(page[..<chosen.start])
        func resolve(_ string: String) -> URL? {
            URL(string: string, relativeTo: pageURL ?? base)?.absoluteURL
        }

        // softsub first, then hardsub, like ani-cli
        for kind in mode == .dub ? ["dub"] : ["ssub", "sub"] {
            guard let track = tracks.first(where: { $0["track"]?.string == kind }) else { continue }
            var sources: [StreamInfo] = []
            for provider in track.objects(where: { $0["provider"]?.string != nil }) {
                let providerName = provider["provider"]?.string ?? ""
                let subtitles = subtitleTracks(in: .object(provider), hoisted: hoisted, resolve: resolve)
                for server in JSValue.object(provider).objects(where: { $0["server"]?.string != nil }) {
                    let serverValue = JSValue.object(server)
                    let name = server["server"]?.string ?? ""
                    let referer = serverValue.first("Referer")?.string ?? serverValue.first("referer")?.string ?? ""
                    var origin = serverValue.first("Origin")?.string ?? serverValue.first("origin")?.string
                    if origin?.isEmpty ?? true, let url = URL(string: referer), let scheme = url.scheme, let host = url.host() {
                        origin = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
                    }
                    for stream in serverValue.first("streams")?.array ?? [] {
                        guard let raw = stream["url"]?.string, !raw.isEmpty, let url = resolve(raw) else { continue }
                        // a link that names the other mode ("…/dub/…" under sub) is filed wrong
                        if let named = AudioLanguage.suggestedMode(of: url), named != mode { continue }
                        let format = stream["format"]?.string?.lowercased() ?? (url.pathExtension == "m3u8" ? "hls" : "")
                        let label = [providerName, name].filter { !$0.isEmpty }.joined(separator: " · ")
                        var variants: [StreamVariant] = []
                        if !format.contains("hls") {
                            // a direct file: its quality is all there is
                            let height = stream["quality"]?.string.flatMap { Int($0.filter(\.isNumber)) } ?? 0
                            variants = [StreamVariant(height: height, width: 0, bandwidth: 0, url: url)]
                        }
                        sources.append(StreamInfo(master: url, variants: variants, referer: referer,
                                                  subtitles: subtitles, malID: malID, origin: origin,
                                                  source: .miruro, server: label.isEmpty ? nil : label))
                    }
                }
            }
            if !sources.isEmpty { return sources }
        }
        return []
    }

    /// The provider's subtitle list: inline objects, or a hoisted `a[0]={…}` array it refers to.
    /// English comes first and is the default, the one ani-cli picks.
    static func subtitleTracks(in provider: JSValue, hoisted: String, resolve: (String) -> URL?) -> [SubtitleTrack] {
        func isSubtitle(_ entry: [String: JSValue]) -> Bool {
            (entry["file"] ?? entry["url"] ?? entry["src"])?.string != nil
                && (entry["language"] ?? entry["label"] ?? entry["lang"] ?? entry["srclang"]) != nil
                && entry["kind"]?.string != "thumbnails"
        }
        var entries = provider.objects(where: isSubtitle)
        if entries.isEmpty, case .reference(let name)? = provider.first("subtitles") {
            entries = JSValue.array(JSLiteral.hoistedArray(named: name, in: hoisted)).objects(where: isSubtitle)
        }

        func isEnglish(_ entry: [String: JSValue]) -> Bool {
            let language = (entry["language"] ?? entry["lang"] ?? entry["srclang"])?.string?.lowercased() ?? ""
            let label = entry["label"]?.string?.lowercased() ?? ""
            // a label wins: some players tag every track "en" whatever its language
            if !label.isEmpty { return label.hasPrefix("english") || label == "en" }
            return language == "en" || language == "eng" || language.hasPrefix("en-") || language == "english"
        }

        var tracks: [(track: SubtitleTrack, english: Bool, flagged: Bool)] = []
        for entry in entries {
            guard let file = (entry["file"] ?? entry["url"] ?? entry["src"])?.string, let url = resolve(file),
                  !tracks.contains(where: { $0.track.url == url })
            else { continue }
            let label = entry["label"]?.string ?? (entry["language"] ?? entry["lang"])?.string ?? "Subtitles"
            tracks.append((SubtitleTrack(label: label, url: url, isDefault: false), isEnglish(entry),
                           entry["default"]?.bool == true))
        }
        let english = tracks.filter { $0.english }
        let chosen = (english.first(where: { $0.flagged }) ?? english.first)?.track.url
        let ordered = english + tracks.filter { !$0.english }
        return ordered.map { SubtitleTrack(label: $0.track.label, url: $0.track.url, isDefault: $0.track.url == chosen) }
    }
}

/// Miruro ids resolved during this run, keyed by the app's stable id.
nonisolated private final class PathCache: @unchecked Sendable {
    static let shared = PathCache()
    private let lock = NSLock()
    private var paths: [String: String] = [:]

    func path(for id: String) -> String? { lock.withLock { paths[id] } }
    func set(_ path: String, for id: String) { lock.withLock { paths[id] = path } }
}
