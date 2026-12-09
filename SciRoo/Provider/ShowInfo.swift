import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// What a show page says about the show, from AniList by MAL id: synopsis, score, format,
/// status, season, studio, genres, art, and the franchise's seasons in order (plus its movies
/// and specials), so another season is a tap away instead of another search.
nonisolated struct ShowInfo: Codable, Hashable, Sendable {
    /// A season, movie or special in the franchise.
    nonisolated struct Entry: Codable, Hashable, Sendable, Identifiable {
        let anilistID: Int
        var malID: Int?
        var title: String
        var altTitles: [String] = []
        /// AniList's format: TV, TV_SHORT, ONA, MOVIE, OVA, SPECIAL, MUSIC.
        var format: String?
        var year: Int?
        var month: Int?
        var episodes: Int?
        /// Its cover, card-sized; `poster` is the same, larger.
        var cover: URL?
        var status: String?
        var poster: URL?
        var id: Int { anilistID }

        var isSeason: Bool { ["TV", "TV_SHORT", "ONA"].contains(format ?? "") }
        var formatLabel: String? { ShowInfo.formatLabel(format) }
    }

    let malID: Int
    var anilistID: Int
    var title: String
    var synopsis: String?
    /// 0–100.
    var score: Int?
    var format: String?
    var episodes: Int?
    var status: String?
    /// WINTER, SPRING, SUMMER, FALL.
    var season: String?
    var seasonYear: Int?
    /// Minutes per episode (a movie's running time).
    var duration: Int?
    /// When it starts (or started) airing, as far as it's known.
    var startYear: Int?
    var startMonth: Int?
    var startDay: Int?
    var studios: [String] = []
    var genres: [String] = []
    var banner: URL?
    var cover: URL?
    /// The cover's main colour, `#rrggbb`.
    var color: String?
    /// The franchise's TV seasons in order, this one included.
    var seasons: [Entry] = []
    /// Its movies, OVAs and specials in order.
    var related: [Entry] = []
    /// The series' own cover: its first season's (see `applySeriesArt`).
    var seriesCover: URL?
    var fetched: Date = .now

    var formatLabel: String? { Self.formatLabel(format) }

    /// A TV season (TV, TV short or ONA), not a movie or special.
    var isSeason: Bool { ["TV", "TV_SHORT", "ONA"].contains(format ?? "") }

    /// The cover the show is listed with outside its page (search, Browse, Continue Watching,
    /// the Library): the series', the same for each of its seasons and movies; a show that's no
    /// series' (a lone movie) its own.
    var showCover: URL? { seriesCover ?? cover }

    /// Takes the series' cover from its first season (its first TV season, if it has one).
    static func applySeriesArt(to info: inout ShowInfo) {
        guard let first = info.seasons.first(where: { $0.format == "TV" }) ?? info.seasons.first,
              first.anilistID != info.anilistID
        else {
            info.seriesCover = info.cover
            return
        }
        info.seriesCover = first.poster ?? first.cover
    }

    /// Not out yet: AniList says so and its start date (where known) is still to come. A
    /// source can list a placeholder episode for it; there's nothing to play.
    func isUnreleased(today: String) -> Bool {
        guard status == "NOT_YET_RELEASED" else { return false }
        guard let startYear else { return true }
        // an unknown month or day as late as it could be: "May 2027" is out by June
        let start = String(format: "%04d-%02d-%02d", startYear, startMonth ?? 12, startDay ?? 31)
        return start > today
    }

    /// "Premieres May 14, 2027", "Premieres May 2027" or "Premieres 2027".
    var premiereLabel: String {
        guard let startYear else { return "Not out yet" }
        guard let startMonth else { return "Premieres \(startYear)" }
        var parts = DateComponents()
        parts.year = startYear
        parts.month = startMonth
        parts.day = startDay ?? 1
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return "Premieres \(startYear)" }
        return "Premieres " + (startDay == nil
            ? date.formatted(.dateTime.month(.wide).year())
            : date.formatted(.dateTime.month(.abbreviated).day().year()))
    }

    /// A movie's running time: "1 h 47 min", "47 min".
    var runtimeLabel: String? {
        guard let duration, duration > 0 else { return nil }
        guard duration >= 60 else { return "\(duration) min" }
        return duration % 60 == 0 ? "\(duration / 60) h" : "\(duration / 60) h \(duration % 60) min"
    }

    var statusLabel: String? {
        switch status {
        case "FINISHED": "Finished"
        case "RELEASING": "Airing"
        case "NOT_YET_RELEASED": "Upcoming"
        case "CANCELLED": "Cancelled"
        case "HIATUS": "On hiatus"
        default: nil
        }
    }

    /// "Fall 2023".
    var seasonLabel: String? {
        guard let seasonYear else { return nil }
        guard let season else { return String(seasonYear) }
        return "\(season.prefix(1))\(season.dropFirst().lowercased()) \(seasonYear)"
    }

    static func formatLabel(_ format: String?) -> String? {
        switch format {
        case "TV": "TV"
        case "TV_SHORT": "TV Short"
        case "ONA": "ONA"
        case "MOVIE": "Movie"
        case "OVA": "OVA"
        case "SPECIAL": "Special"
        case "MUSIC": "Music"
        default: nil
        }
    }
}

nonisolated enum ShowInfoProvider {
    static let lifetime: TimeInterval = 24 * 3600

    /// The show's info and franchise, kept in memory and on disk for a day.
    @concurrent
    static func info(malID: Int) async -> ShowInfo? {
        if let kept = memory.value(for: String(malID)) { return kept }
        let file = AppFolders.caches.appending(path: "shows/v3/\(malID).json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(ShowInfo.self, from: data),
           Date.now.timeIntervalSince(saved.fetched) < lifetime {
            memory.store(saved, for: String(malID))
            return saved
        }
        guard let data = try? await query(#"query { media: Media(idMal: \#(malID), type: ANIME) { \#(detailFields) } }"#),
              var info = parseInfo(data, malID: malID)
        else { return nil }
        let franchise = await franchise(from: data)
        info.seasons = franchise.filter(\.isSeason)
        info.related = franchise.filter { !$0.isSeason && $0.format != "MUSIC" }
        ShowInfo.applySeriesArt(to: &info)
        memory.store(info, for: String(malID))
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(info).write(to: file, options: .atomic)
        return info
    }

    /// The info if it's in memory already (no request).
    static func cached(malID: Int) -> ShowInfo? {
        memory.value(for: String(malID))
    }

    // MARK: The franchise

    /// The show and everything its sequel and prequel links lead to, a level at a time (each
    /// level one request for all its entries), oldest first.
    @concurrent
    static func franchise(from data: Data) async -> [ShowInfo.Entry] {
        guard let media = mediaObjects(in: data).first, let current = entry(media) else { return [] }
        var nodes: [Int: ShowInfo.Entry] = [current.anilistID: current]
        var frontier = chainNeighbours(of: media)
        var level = 0
        while !frontier.isEmpty, level < 8, nodes.count < 24 {
            level += 1
            let batch = Array(frontier.subtracting(nodes.keys).prefix(10))
            frontier = []
            guard !batch.isEmpty else { break }
            let aliases = batch.enumerated().map { "m\($0.offset): Media(id: \($0.element), type: ANIME) { \(nodeFields) }" }
            guard let answer = try? await query("query { \(aliases.joined(separator: " ")) }") else { break }
            for object in mediaObjects(in: answer) {
                guard let found = entry(object) else { continue }
                nodes[found.anilistID] = found
                frontier.formUnion(chainNeighbours(of: object))
            }
            frontier.subtract(nodes.keys)
        }
        return order(Array(nodes.values))
    }

    /// Oldest first (by start date, then AniList id).
    static func order(_ entries: [ShowInfo.Entry]) -> [ShowInfo.Entry] {
        entries.sorted { a, b in
            let ka = (a.year ?? 9999, a.month ?? 13, a.anilistID), kb = (b.year ?? 9999, b.month ?? 13, b.anilistID)
            return ka < kb
        }
    }

    /// AniList ids of the entries directly before and after this one (sequels and prequels).
    static func chainNeighbours(of media: [String: Any]) -> Set<Int> {
        let edges = (media["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return Set(edges.compactMap { edge -> Int? in
            guard let type = edge["relationType"] as? String, type == "SEQUEL" || type == "PREQUEL",
                  let node = edge["node"] as? [String: Any], (node["type"] as? String ?? "ANIME") == "ANIME"
            else { return nil }
            return node["id"] as? Int
        })
    }

    // MARK: Parsing (pure, covered by unit tests)

    static func parseInfo(_ data: Data, malID: Int) -> ShowInfo? {
        guard let media = mediaObjects(in: data).first, let id = media["id"] as? Int else { return nil }
        let titles = media["title"] as? [String: Any]
        let title = (titles?["english"] as? String) ?? (titles?["romaji"] as? String) ?? ""
        let cover = media["coverImage"] as? [String: Any]
        let studios = ((media["studios"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let start = media["startDate"] as? [String: Any]
        return ShowInfo(
            malID: malID, anilistID: id, title: title,
            synopsis: (media["description"] as? String).map(cleanSynopsis).flatMap { $0.isEmpty ? nil : $0 },
            score: media["averageScore"] as? Int ?? media["meanScore"] as? Int,
            format: media["format"] as? String, episodes: media["episodes"] as? Int, status: media["status"] as? String,
            season: media["season"] as? String, seasonYear: media["seasonYear"] as? Int, duration: media["duration"] as? Int,
            startYear: start?["year"] as? Int, startMonth: start?["month"] as? Int, startDay: start?["day"] as? Int,
            studios: Array(studios.prefix(2)), genres: media["genres"] as? [String] ?? [],
            banner: (media["bannerImage"] as? String).flatMap { URL(string: $0) },
            cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) },
            color: cover?["color"] as? String)
    }

    static func entry(_ media: [String: Any]) -> ShowInfo.Entry? {
        guard let id = media["id"] as? Int else { return nil }
        let titles = media["title"] as? [String: Any]
        let english = titles?["english"] as? String, romaji = titles?["romaji"] as? String
        guard let title = english ?? romaji else { return nil }
        let start = media["startDate"] as? [String: Any]
        let cover = media["coverImage"] as? [String: Any]
        let others = ([romaji, english].compactMap { $0 } + (media["synonyms"] as? [String] ?? [])).filter { $0 != title }
        return ShowInfo.Entry(anilistID: id, malID: media["idMal"] as? Int, title: title, altTitles: others,
                              format: media["format"] as? String, year: start?["year"] as? Int, month: start?["month"] as? Int,
                              episodes: media["episodes"] as? Int,
                              cover: ((cover?["large"] ?? cover?["medium"]) as? String).flatMap { URL(string: $0) },
                              status: media["status"] as? String,
                              poster: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) })
    }

    /// AniList descriptions carry `<br>`, `<i>` and a "(Source: …)" line: plain paragraphs.
    static func cleanSynopsis(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<br>\n", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .htmlDecoded
        text = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                let lower = line.lowercased()
                return !(lower.hasPrefix("(source:") || lower.hasPrefix("source:") || lower.hasPrefix("[written by")
                         || lower.hasPrefix("(written by") || lower.hasPrefix("note:"))
            }
            .joined(separator: "\n")
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every media object in an answer (`media`, `m0`, `m1`, …).
    static func mediaObjects(in data: Data) -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any]
        else { return [] }
        return payload.keys.sorted().compactMap { payload[$0] as? [String: Any] }
    }

    // MARK: Requests

    static let nodeFields = "id idMal type format status episodes title { english romaji } synonyms startDate { year month } coverImage { extraLarge large } relations { edges { relationType node { id type } } }"
    static let detailFields = "id idMal type format status episodes season seasonYear duration averageScore meanScore genres description(asHtml: false) bannerImage title { english romaji } synonyms startDate { year month day } studios(isMain: true) { nodes { name } } coverImage { extraLarge large color } relations { edges { relationType node { id type } } }"

    /// One AniList GraphQL request; text from the user (a search) goes in `variables`, never
    /// into the query itself. AniList allows so many requests a minute (30 while it's under
    /// load): after it says "too many", requests that can wait (a show page's) wait for its
    /// window to reset, up to 15 seconds, and those that can't (covers, grouping a search) fail
    /// at once rather than add to it.
    @concurrent
    static func query(_ graphQL: String, variables: [String: String] = [:],
                      timeout: TimeInterval = 10, waits: Bool = true) async throws -> Data {
        let blocked = AniListGate.shared.blockedUntil.timeIntervalSinceNow
        if blocked > 0 {
            guard waits, blocked <= 15 else { throw ProviderError.badResponse("AniList (too many requests)") }
            try await Task.sleep(for: .seconds(blocked))
        }
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["query": graphQL]
        if !variables.isEmpty { body["variables"] = variables }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await SafariHTTPClient.shared.session.data(for: request)
        let http = response as? HTTPURLResponse
        if http?.statusCode == 429 {
            AniListGate.shared.block(for: http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 60)
            throw ProviderError.badResponse("AniList (too many requests)")
        }
        guard http?.statusCode == 200 else { throw ProviderError.badResponse("AniList") }
        return data
    }

    private static let memory = TimedCache<ShowInfo>(lifetime: lifetime, limit: 60)
}

/// When AniList's request window resets, after it said "too many requests".
nonisolated final class AniListGate: @unchecked Sendable {
    static let shared = AniListGate()
    private let lock = NSLock()
    private var until: Date = .distantPast

    var blockedUntil: Date { lock.withLock { until } }

    func block(for seconds: TimeInterval) {
        lock.withLock { until = max(until, .now + min(max(seconds, 1), 120)) }
    }
}
