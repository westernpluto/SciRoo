import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// The show's episodes as the anime databases list them (ani.zip, which gathers AniDB, TVDB and
/// AniList by MAL id): every episode's number, title, air date and still. The streaming sources
/// are no catalogue (AnimeHeaven has One Piece 1–130 and 1033–1180 and nothing between; AnimeGG
/// drops single episodes), so the list comes from here and the sources only provide streams.
nonisolated enum EpisodeGuide {
    nonisolated struct Entry: Codable, Hashable, Sendable {
        let number: Int
        var title: String?
        /// `YYYY-MM-DD`.
        var airDate: String?
        var image: URL?
        var overview: String? = nil
        /// Minutes.
        var runtime: Int? = nil
        /// Out of 10.
        var rating: Double? = nil
    }

    /// The show's artwork on TheTVDB (through ani.zip): the same for every season of a series.
    nonisolated struct Art: Codable, Hashable, Sendable {
        /// A wide background, 1920 × 1080.
        var fanart: URL?
        /// A poster, 680 × 1000.
        var poster: URL?
        /// Its name as it's drawn in its titles, on nothing (a PNG).
        var logo: URL? = nil
    }

    nonisolated struct Guide: Codable, Sendable {
        let malID: Int
        var anilistID: Int?
        /// Regular episodes in order (specials aren't numbered the way sources number them).
        /// None for a movie or a show not out yet (kept for its art).
        var entries: [Entry]
        var art: Art? = nil
        /// TheTVDB's series: the same for every season (and many a movie) of a show.
        var tvdbID: Int? = nil
        /// Its season there (0: TheTVDB files it among the series' specials).
        var tvdbSeason: Int? = nil
        var fetched: Date = .now

        /// Episodes out by `today` (`YYYY-MM-DD`). An undated entry counts when it's between
        /// aired ones (an old show with gaps in its dates); undated ones after the last aired
        /// episode are placeholders for episodes to come (One Piece 1181–1184 in December 2026).
        /// A guide with no dates at all is taken as all out.
        func aired(by today: String) -> [Entry] {
            guard entries.contains(where: { $0.airDate != nil }) else { return entries }
            let lastAired = entries.last { ($0.airDate.map { $0 <= today }) ?? false }?.number ?? 0
            return entries.filter { entry in
                if let date = entry.airDate { return date <= today }
                return entry.number <= lastAired
            }
        }

        /// The next episode with an air date still to come.
        func upcoming(after today: String) -> Entry? {
            entries.first { ($0.airDate.map { $0 > today }) ?? false }
        }
    }

    /// How long a guide is kept before it's asked for again (new episodes air weekly).
    static let lifetime: TimeInterval = 12 * 3600

    /// The guide for a MAL id: kept in memory and on disk, fetched when older than `lifetime`;
    /// nil when the show isn't in it or it can't be reached (then the sources' lists are used).
    @concurrent
    static func guide(malID: Int) async -> Guide? {
        if let kept = memory.value(for: String(malID)) { return kept }
        let file = AppFolders.caches.appending(path: "guides/v5/\(malID).json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Guide.self, from: data),
           Date.now.timeIntervalSince(saved.fetched) < lifetime {
            memory.store(saved, for: String(malID))
            return saved
        }
        guard let url = URL(string: "https://api.ani.zip/mappings?mal_id=\(malID)"),
              let (data, response) = try? await SafariHTTPClient.shared.session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let guide = parse(data, malID: malID)
        else { return nil }
        memory.store(guide, for: String(malID))
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(guide).write(to: file, options: .atomic)
        return guide
    }

    /// The guide if it's already in memory (no request).
    static func cached(malID: Int) -> Guide? {
        memory.value(for: String(malID))
    }

    /// ani.zip's `mappings` answer: `episodes` keyed "1", "2", … (and "S1"… for specials, skipped).
    static func parse(_ data: Data, malID: Int) -> Guide? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let episodes = root["episodes"] as? [String: Any] ?? [:]
        var entries: [Entry] = []
        var seasons: [Int: Int] = [:]
        for (key, value) in episodes {
            guard let number = Int(key), number > 0, let episode = value as? [String: Any] else { continue }
            if let season = episode["seasonNumber"] as? Int { seasons[season, default: 0] += 1 }
            let titles = episode["title"] as? [String: Any]
            let title = [titles?["en"], titles?["x-jat"], titles?["ja"]].lazy
                .compactMap { ($0 as? String).map { tidied($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                .first { !$0.isEmpty }
            let airDate = (episode["airDate"] as? String ?? episode["airdate"] as? String).map { String($0.prefix(10)) }
            let image = (episode["image"] as? String).flatMap { URL(string: $0) }
            // "overview", else "summary" without its "Source: Crunchyroll" line
            let overview = ((episode["overview"] as? String) ?? (episode["summary"] as? String))
                .map { text in
                    tidied(text.components(separatedBy: "\n").filter { !$0.lowercased().hasPrefix("source:") }
                        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .flatMap { $0.isEmpty ? nil : $0 }
            let runtime = (episode["runtime"] as? Int) ?? (episode["runtime"] as? String).flatMap { Int($0) }
                ?? (episode["length"] as? Int) ?? (episode["length"] as? String).flatMap { Int($0) }
            let rating = (episode["rating"] as? Double) ?? (episode["rating"] as? String).flatMap { Double($0) }
            entries.append(Entry(number: number, title: title, airDate: airDate?.isEmpty == false ? airDate : nil, image: image,
                                 overview: overview, runtime: runtime.flatMap { $0 > 0 ? $0 : nil },
                                 rating: rating.flatMap { $0 > 0 ? $0 : nil }))
        }
        let art = parseArt(root["images"] as? [[String: Any]] ?? [])
        guard !entries.isEmpty || art != nil else { return nil }
        let mappings = root["mappings"] as? [String: Any]
        return Guide(malID: malID, anilistID: mappings?["anilist_id"] as? Int,
                     entries: entries.sorted { $0.number < $1.number }, art: art,
                     tvdbID: mappings?["thetvdb_id"] as? Int,
                     tvdbSeason: seasons.max { $0.value < $1.value }?.key)
    }

    /// `images`: `{coverType: "Fanart" | "Poster" | "Banner" | "Clearlogo", url}`. TVDB's
    /// placeholder ("…/blank/…") isn't art.
    static func parseArt(_ images: [[String: Any]]) -> Art? {
        func url(_ type: String) -> URL? {
            images.lazy.filter { ($0["coverType"] as? String) == type }
                .compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) }
                .first { !$0.path().contains("/blank/") }
        }
        let art = Art(fanart: url("Fanart"), poster: url("Poster"), logo: url("Clearlogo"))
        return art.fanart == nil && art.poster == nil ? nil : art
    }

    /// The guide's text with its quirks smoothed: it writes apostrophes as backticks ("I`m Luffy!").
    static func tidied(_ text: String) -> String {
        guard text.contains("`") || text.contains("´") else { return text }
        return text.replacingOccurrences(of: "`", with: "\u{2019}").replacingOccurrences(of: "´", with: "\u{2019}")
    }

    /// Today in Japan (`YYYY-MM-DD`), where the guide's air dates are.
    static var today: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    /// The show's list: every aired episode in the guide, as the source lists it where it does
    /// (its id plays it) and by number where it doesn't, plus the source's own extras (half
    /// episodes, an episode out before the guide has it). Titles, dates and stills come from the
    /// guide. Nil when the guide can't be this show's (the source runs well past it).
    static func combine(_ episodes: [Episode], with guide: Guide, today: String,
                        guideOnlySource: Source) -> [Episode]? {
        guard !guide.entries.isEmpty else { return nil } // art only: the source's list as it is
        let aired = guide.aired(by: today)
        let sourceLast = episodes.compactMap(\.integerNumber).max() ?? 0
        let guideLast = guide.entries.last?.number ?? 0
        if sourceLast > guideLast + max(3, guideLast / 2) { return nil } // a different show
        var byNumber: [Int: Episode] = [:]
        var extras: [Episode] = []
        for episode in episodes {
            if let number = episode.integerNumber {
                if byNumber[number] == nil { byNumber[number] = episode }
            } else {
                extras.append(episode)
            }
        }
        var combined: [Episode] = []
        var listed = Set<Int>()
        for entry in aired where listed.insert(entry.number).inserted {
            var episode = byNumber[entry.number]
                ?? Episode.guideOnly(number: entry.number, source: guideOnlySource)
            episode.title = entry.title
            episode.airDate = entry.airDate
            episode.thumbnail = entry.image
            episode.overview = entry.overview
            episode.runtime = entry.runtime
            episode.rating = entry.rating
            combined.append(episode)
        }
        // a source that's ahead of the guide (an episode out today) keeps it
        for (number, episode) in byNumber where !listed.contains(number) { combined.append(episode) }
        return (combined + extras).sorted { $0.sortKey < $1.sortKey }
    }

    private static let memory = TimedCache<Guide>(lifetime: lifetime, limit: 50)
}
