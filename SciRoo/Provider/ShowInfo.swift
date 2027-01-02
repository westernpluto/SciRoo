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
        var cover: URL?
        var status: String?
        var id: Int { anilistID }

        /// A season of the series: TV or a TV short, or an ONA series (a one-episode ONA, like
        /// One Piece's "MONSTERS", is a special).
        var isSeason: Bool {
            switch format {
            case "TV", "TV_SHORT": true
            case "ONA": episodes != 1
            default: false
            }
        }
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
    /// Its movies, OVAs, specials, side stories, recaps and spin-offs in order.
    var related: [Entry] = []

    /// The franchise's movies, and everything else that isn't a season (specials, OVAs, shorts).
    var movies: [Entry] { related.filter { $0.format == "MOVIE" } }
    var specials: [Entry] { related.filter { $0.format != "MOVIE" } }
    var fetched: Date = .now

    var formatLabel: String? { Self.formatLabel(format) }

    /// A source's episodes without the stray some list beside a movie, an "Episode 0" (One Piece's first):
    /// taken for a series, the movie's page had Play start that.
    static func withoutStrays(_ episodes: [Episode], format: String?, count: Int?) -> [Episode] {
        guard format == "MOVIE", (count ?? 1) == 1, episodes.count > 1, episodes.contains(where: { $0.number == "1" }) else { return episodes }
        return episodes.filter { $0.number != "0" }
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
    static func info(malID: Int, franchise known: ShowInfo? = nil) async -> ShowInfo? {
        if let kept = memory.value(for: String(malID)) { return kept }
        let file = AppFolders.caches.appending(path: "shows/v8/\(malID).json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(ShowInfo.self, from: data),
           Date.now.timeIntervalSince(saved.fetched) < lifetime {
            memory.store(saved, for: String(malID))
            return saved
        }
        guard let data = try? await query(#"query { media: Media(idMal: \#(malID), type: ANIME) { \#(detailFields) } }"#),
              var info = parseInfo(data, malID: malID)
        else { return nil }
        if let known, (known.seasons + known.related).contains(where: { $0.malID == malID }) {
            // another show of a franchise already walked (a season or movie from its page's
            // rows): its franchise is that one, one request instead of a walk
            info.seasons = known.seasons
            info.related = known.related
        } else {
            let franchise = await franchise(from: data)
            info.seasons = franchise.chain.filter(\.isSeason)
            info.related = order((franchise.chain.filter { !$0.isSeason } + franchise.attached).filter { $0.format != "MUSIC" })
            // a walk AniList cut short (too many requests) is shown but not kept: kept, its page
            // would miss seasons for a day (My Hero Academia's last two)
            guard franchise.complete else { return info }
        }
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

    /// The franchise: its chain (the show and everything its sequel and prequel links lead to,
    /// a level at a time, one request a level; a movie or special starts from the series it
    /// belongs to) and what's attached to the chain (its movies, specials, side stories, recaps
    /// and spin-offs, one request), oldest first.
    @concurrent
    static func franchise(from data: Data) async -> (chain: [ShowInfo.Entry], attached: [ShowInfo.Entry], complete: Bool) {
        guard let media = mediaObjects(in: data).first, let current = entry(media) else { return ([], [], true) }
        var complete = true
        var chain: [Int: ShowInfo.Entry] = [current.anilistID: current]
        var objects: [[String: Any]] = [media]
        let names = seriesNames(of: media)
        var frontier = chainNeighbours(of: media).union(sameNamed(of: media, names: names))
        if !current.isSeason { frontier.formUnion(neighbours(of: media, types: ["PARENT"])) }
        var level = 0
        while !frontier.isEmpty, level < 10, chain.count < 40 {
            level += 1
            let batch = Array(frontier.subtracting(chain.keys)).sorted().prefix(50)
            frontier = []
            guard !batch.isEmpty else { break }
            guard let answer = try? await query(ids: Array(batch), fields: nodeFields) else {
                complete = false
                break
            }
            for object in pageMedia(in: answer) {
                guard let found = entry(object) else { continue }
                chain[found.anilistID] = found
                objects.append(object)
                frontier.formUnion(chainNeighbours(of: object).union(sameNamed(of: object, names: names)))
            }
            frontier.subtract(chain.keys)
        }
        let hung = Set(objects.flatMap { neighbours(of: $0, types: attachedRelations) }).subtracting(chain.keys)
        var attached: [ShowInfo.Entry] = []
        if !hung.isEmpty {
            if let answer = try? await query(ids: Array(hung.sorted().prefix(50)), fields: attachedFields) {
                attached = pageMedia(in: answer).compactMap(entry)
            } else {
                complete = false
            }
        }
        return (order(Array(chain.values)), order(attached), complete)
    }

    /// Relations that hang a show off a series: its side stories (movies, specials, OVAs), its
    /// recaps and compilations, its spin-offs, and the series a movie or special belongs to.
    /// Not crossovers (CHARACTER), other adaptations (ALTERNATIVE) or the manga.
    static let attachedRelations: Set<String> = ["SIDE_STORY", "SUMMARY", "COMPILATION", "CONTAINS", "SPIN_OFF", "PARENT"]
    /// Every relation that makes a show part of the same series, for grouping a search.
    static let franchiseRelations: Set<String> = attachedRelations.union(["SEQUEL", "PREQUEL"])

    /// AniList ids of the anime this one is related to in one of those ways.
    static func neighbours(of media: [String: Any], types: Set<String>) -> Set<Int> {
        let edges = (media["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return Set(edges.compactMap { edge -> Int? in
            guard let type = edge["relationType"] as? String, types.contains(type),
                  let node = edge["node"] as? [String: Any], (node["type"] as? String ?? "ANIME") == "ANIME"
            else { return nil }
            return node["id"] as? Int
        })
    }

    /// `Page.media` of an answer.
    static func pageMedia(in data: Data) -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any]
        else { return [] }
        return page["media"] as? [[String: Any]] ?? []
    }

    /// Up to 50 anime by AniList id, in one request.
    @concurrent
    private static func query(ids: [Int], fields: String) async throws -> Data {
        try await query("query { Page(perPage: 50) { media(id_in: \(ids), type: ANIME) { \(fields) } } }")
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
        neighbours(of: media, types: ["SEQUEL", "PREQUEL"])
    }

    /// A show's names without their seasons ("Cyberpunk: Edgerunners 2" → "cyberpunk
    /// edgerunners"), to tell its other seasons by.
    static func seriesNames(of media: [String: Any]) -> Set<String> {
        let titles = media["title"] as? [String: Any]
        return Set([titles?["english"], titles?["romaji"]].compactMap { $0 as? String }
            .map { SeriesGrouping.seriesKey(Anime.matchKey($0)) }.filter { !$0.isEmpty })
    }

    /// Shows AniList links only as OTHER that are the same show by name: another season with a
    /// new story ("Cyberpunk: Edgerunners 2" to "Cyberpunk: Edgerunners"; TheTVDB has them as
    /// seasons 1 and 2 of one series). Music videos and crossovers have other names.
    static func sameNamed(of media: [String: Any], names: Set<String>) -> Set<Int> {
        let edges = (media["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return Set(edges.compactMap { edge -> Int? in
            guard edge["relationType"] as? String == "OTHER", let node = edge["node"] as? [String: Any],
                  (node["type"] as? String ?? "ANIME") == "ANIME", node["format"] as? String != "MUSIC",
                  let id = node["id"] as? Int, !seriesNames(of: node).isDisjoint(with: names)
            else { return nil }
            return id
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
                              // the large one: the cards are 96 points wide, 288 pixels and more
                              cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) },
                              status: media["status"] as? String)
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

    /// An attached entry's fields: no relations (the chain's are what's followed).
    static let attachedFields = "id idMal type format status episodes title { english romaji } synonyms startDate { year month } coverImage { extraLarge large }"
    static let nodeFields = "id idMal type format status episodes title { english romaji } synonyms startDate { year month } coverImage { extraLarge large } relations { edges { relationType node { id type format title { english romaji } } } }"
    static let detailFields = "id idMal type format status episodes season seasonYear duration averageScore meanScore genres description(asHtml: false) bannerImage title { english romaji } synonyms startDate { year month day } studios(isMain: true) { nodes { name } } coverImage { extraLarge large color } relations { edges { relationType node { id type format title { english romaji } } } }"

    /// One AniList GraphQL request; text from the user (a search) goes in `variables`, never
    /// into the query itself. AniList allows so many requests a minute (30 while it's under
    /// load): after it says "too many", requests that can wait (a show page's) wait for its
    /// window to reset, up to 15 seconds, and those that can't (covers, grouping a search) fail
    /// at once rather than add to it.
    @concurrent
    static func query(_ graphQL: String, variables: [String: String] = [:], integers: [String: Int] = [:],
                      timeout: TimeInterval = 10, waits: Bool = true) async throws -> Data {
        let blocked = AniListGate.shared.blockedUntil.timeIntervalSinceNow
        if blocked > 0 {
            guard waits, blocked <= 15 else { throw ProviderError.busy("AniList") }
            try await Task.sleep(for: .seconds(blocked))
        }
        // the minute's last few requests are kept for show pages (their info and seasons)
        if !waits, AniListGate.shared.reserveReached { throw ProviderError.busy("AniList") }
        let endpoint = URL(string: "https://graphql.anilist.co")!
        RequestLog.shared.record(endpoint) // counted in request budgets like the sites' requests
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["query": graphQL]
        var values: [String: Any] = variables
        for (name, value) in integers { values[name] = value }
        if !values.isEmpty { body["variables"] = values }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await SafariHTTPClient.shared.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError() // (the page went away: nothing's wrong)
        }
        let http = response as? HTTPURLResponse
        AniListGate.shared.record(remaining: http?.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap { Int($0) })
        if http?.statusCode == 429 {
            AniListGate.shared.block(for: http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 60)
            throw ProviderError.busy("AniList")
        }
        guard http?.statusCode == 200 else { throw ProviderError.badResponse("AniList") }
        return data
    }

    private static let memory = TimedCache<ShowInfo>(lifetime: lifetime, limit: 60)
}

/// When AniList's request window resets, after it said "too many requests".
nonisolated final class AniListGate: @unchecked Sendable {
    static let shared = AniListGate()
    /// Requests left in AniList's minute at which background ones (covers, grouping a search)
    /// hold back.
    static let reserve = 8
    private let lock = NSLock()
    private var until: Date = .distantPast
    private var remaining: Int?
    private var remainingAt: Date = .distantPast

    var blockedUntil: Date { lock.withLock { until } }

    func block(for seconds: TimeInterval) {
        lock.withLock { until = max(until, .now + min(max(seconds, 1), 120)) }
    }

    /// What AniList said is left of its minute, with the last answer.
    func record(remaining: Int?) {
        guard let remaining else { return }
        lock.withLock {
            self.remaining = remaining
            remainingAt = .now
        }
    }

    /// Few requests left in this minute: background ones wait for the next.
    var reserveReached: Bool {
        lock.withLock {
            guard let remaining, Date.now.timeIntervalSince(remainingAt) < 60 else { return false }
            return remaining <= Self.reserve
        }
    }
}

nonisolated extension ShowInfo.Entry {
    /// A show from an AniList list (its id "anilist:N"), to be found on the sources when opened.
    init?(listed anime: Anime) {
        guard anime.id.hasPrefix("anilist:"), let id = Int(anime.id.dropFirst("anilist:".count)) else { return nil }
        self.init(anilistID: id, malID: anime.malID, title: anime.title, altTitles: anime.altTitles, cover: anime.poster)
    }
}
