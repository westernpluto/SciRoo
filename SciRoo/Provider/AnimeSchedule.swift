import Foundation

/// What's on, from AniList (the anime database the show pages use): the shows airing now, by
/// the weekday they air, with their next episode and its time; and any season's anime, most
/// popular first. A show opens on the sources the way one from a show page's seasons row does.
nonisolated enum AnimeSchedule {
    nonisolated enum Season: String, CaseIterable, Codable, Hashable, Sendable {
        case winter = "WINTER", spring = "SPRING", summer = "SUMMER", fall = "FALL"

        var label: String { rawValue.prefix(1) + rawValue.dropFirst().lowercased() }

        /// The season a date falls in, by AniList's months: Winter is January to March, Spring
        /// April to June, Summer July to September, Fall October to December.
        static func of(_ date: Date, calendar: Calendar = .current) -> (season: Season, year: Int) {
            let parts = calendar.dateComponents([.year, .month], from: date)
            return (of(month: parts.month ?? 1), parts.year ?? 2026)
        }

        static func of(month: Int) -> Season {
            switch month {
            case 1...3: .winter
            case 4...6: .spring
            case 7...9: .summer
            default: .fall
            }
        }

        /// The season before or after this one (`by` seasons), crossing years.
        func moved(by steps: Int, year: Int) -> (season: Season, year: Int) {
            let all = Season.allCases
            let index = all.firstIndex(of: self)! + steps
            let years = Int((Double(index) / Double(all.count)).rounded(.down))
            return (all[((index % all.count) + all.count) % all.count], year + years)
        }
    }

    /// A show as AniList lists it.
    nonisolated struct Listing: Codable, Hashable, Sendable, Identifiable {
        let anilistID: Int
        var malID: Int?
        var title: String
        var altTitles: [String] = []
        /// TV, TV_SHORT, ONA, MOVIE, OVA, SPECIAL.
        var format: String?
        var episodes: Int?
        var status: String?
        var cover: URL?
        var studio: String?
        var year: Int?
        var month: Int?
        /// While it's airing: its next episode, and when that airs.
        var nextEpisode: Int?
        var nextAiring: Date?

        var id: Int { anilistID }

        /// For finding it on the sources (as a season from a show page's row is found).
        var entry: ShowInfo.Entry {
            ShowInfo.Entry(anilistID: anilistID, malID: malID, title: title, altTitles: altTitles, format: format,
                           year: year, month: month, episodes: episodes, cover: cover, status: status)
        }

        /// For its poster in a list (its series' art; its MAL id saves looking that up).
        var anime: Anime {
            Anime(id: "anilist:\(anilistID)", title: title, malID: malID, poster: cover, altTitles: altTitles)
        }

        /// As a list shows it (its id "anilist:N": found on the sources when it's opened).
        var item: BrowseItem {
            let aired = (nextEpisode ?? 0) > 1 ? nextEpisode.map { $0 - 1 } : nil
            return BrowseItem(anime: anime, type: ShowInfo.formatLabel(format),
                              episodes: format == "MOVIE" ? nil : episodes ?? aired)
        }

        /// "Movie · 2 h", "TV · 12 eps", "ONA".
        var formatCaption: String {
            var parts: [String] = []
            if let label = ShowInfo.formatLabel(format) { parts.append(label) }
            if let episodes, format != "MOVIE" { parts.append(episodes == 1 ? "1 ep" : "\(episodes) eps") }
            if status == "NOT_YET_RELEASED" { parts.append("Upcoming") }
            return parts.joined(separator: " · ")
        }
    }

    nonisolated struct Page: Codable, Sendable {
        var listings: [Listing]
        var hasMore: Bool
        var fetched: Date = .now
    }

    // MARK: Airing now

    /// The shows airing now (the 150 most popular), kept half an hour (`fresh`: asked for again).
    @concurrent
    static func airing(fresh: Bool = false) async throws -> [Listing] {
        let key = "airing"
        if !fresh, let kept = cached(key, lifetime: 1800) { return kept.listings }
        var all: [Listing] = []
        for page in 1...3 {
            let data = try await ShowInfoProvider.query(
                "query ($page: Int) { Page(page: $page, perPage: 50) { pageInfo { hasNextPage } media(status: RELEASING, type: ANIME, isAdult: false, sort: POPULARITY_DESC) { \(fields) } } }",
                integers: ["page": page])
            guard let found = parse(data) else { throw ProviderError.badResponse("AniList's schedule") }
            all += found.listings
            if !found.hasMore { break }
        }
        let listings = all.filter { $0.nextAiring != nil }
        keep(Page(listings: listings, hasMore: false), key)
        return listings
    }

    /// The week ahead, a weekday at a time from today: each airing show under the weekday its
    /// next episode airs (the day it airs every week), in time order. A show on a break (its next
    /// episode more than a week off) isn't this week's.
    static func week(_ listings: [Listing], now: Date = .now, calendar: Calendar = .current) -> [Day] {
        let today = calendar.component(.weekday, from: now)
        var byWeekday: [Int: [Listing]] = [:]
        for listing in listings {
            guard let airing = listing.nextAiring, airing.timeIntervalSince(now) <= 7 * 86400 else { continue }
            byWeekday[calendar.component(.weekday, from: airing), default: []].append(listing)
        }
        return (0..<7).map { offset in
            let weekday = (today - 1 + offset) % 7 + 1
            let shows = (byWeekday[weekday] ?? []).sorted { a, b in
                let ta = timeOfDay(a.nextAiring, calendar), tb = timeOfDay(b.nextAiring, calendar)
                return ta == tb ? a.title < b.title : ta < tb
            }
            let name = offset == 0 ? "Today" : offset == 1 ? "Tomorrow" : calendar.weekdaySymbols[weekday - 1]
            return Day(weekday: weekday, name: name, short: offset == 0 ? "Today" : calendar.shortWeekdaySymbols[weekday - 1],
                       listings: shows)
        }
    }

    /// The next to air of them all, the best known first among those on at the same time.
    static func next(_ listings: [Listing], after now: Date) -> Listing? {
        listings.enumerated().filter { ($0.element.nextAiring ?? .distantPast) > now }
            .min { ($0.element.nextAiring!, $0.offset) < ($1.element.nextAiring!, $1.offset) }?.element
    }

    /// "in 25 min", "in 3 h 20 min", "in 2 days".
    static func countdown(to date: Date, now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        switch minutes {
        case ...0: return "Now"
        case ..<60: return "in \(minutes) min"
        case ..<1440: return minutes % 60 == 0 ? "in \(minutes / 60) h" : "in \(minutes / 60) h \(minutes % 60) min"
        default: return minutes < 2880 ? "in 1 day" : "in \(minutes / 1440) days"
        }
    }

    /// "Today at 9:00 PM", "Tomorrow at 1:30 AM", "Saturday at 11:00 AM".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day = days == 0 ? "Today" : days == 1 ? "Tomorrow" : calendar.weekdaySymbols[calendar.component(.weekday, from: date) - 1]
        return "\(day) at \(time)"
    }

    /// Of a show listed under today: its episode for today is out already (the next one is on
    /// this weekday a week from now, not later today, however many hours off that is).
    static func hasAired(_ listing: Listing, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let airing = listing.nextAiring else { return false }
        return airing > now && !calendar.isDate(airing, inSameDayAs: now)
    }

    nonisolated struct Day: Hashable, Sendable, Identifiable {
        let weekday: Int
        let name: String
        let short: String
        let listings: [Listing]
        var id: Int { weekday }
    }

    private static func timeOfDay(_ date: Date?, _ calendar: Calendar) -> Int {
        guard let date else { return Int.max }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: A season

    /// A season's anime, most popular first, 50 a page. Kept a week for a season that's over,
    /// six hours for this one and those to come.
    @concurrent
    static func season(_ season: Season, year: Int, page: Int = 1, fresh: Bool = false) async throws -> Page {
        let key = "season-\(season.rawValue)-\(year)-\(page)"
        let current = Season.of(.now)
        let over = year < current.year || (year == current.year && Season.allCases.firstIndex(of: season)! < Season.allCases.firstIndex(of: current.season)!)
        if !fresh, let kept = cached(key, lifetime: over ? 7 * 86400 : 6 * 3600) { return kept }
        let data = try await ShowInfoProvider.query(
            "query ($page: Int, $year: Int) { Page(page: $page, perPage: 50) { pageInfo { hasNextPage } media(season: \(season.rawValue), seasonYear: $year, type: ANIME, isAdult: false, sort: POPULARITY_DESC) { \(fields) } } }",
            integers: ["page": page, "year": year])
        guard let found = parse(data) else { throw ProviderError.badResponse("AniList's season") }
        let result = Page(listings: found.listings, hasMore: found.hasMore)
        keep(result, key)
        return result
    }

    // MARK: Answers (pure, covered by unit tests)

    static let fields = "id idMal format episodes status title { english romaji } synonyms coverImage { extraLarge large } studios(isMain: true) { nodes { name } } startDate { year month } nextAiringEpisode { airingAt episode }"

    /// `Page.media` → listings, and whether there's another page.
    static func parse(_ data: Data) -> (listings: [Listing], hasMore: Bool)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any],
              let media = page["media"] as? [[String: Any]]
        else { return nil }
        let hasMore = (page["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool ?? false
        return (media.compactMap(listing), hasMore)
    }

    /// One `Media` object (with `fields`) → a listing.
    static func listing(_ object: [String: Any]) -> Listing? {
        guard let id = object["id"] as? Int else { return nil }
        let titles = object["title"] as? [String: Any]
        let english = titles?["english"] as? String, romaji = titles?["romaji"] as? String
        guard let title = english ?? romaji else { return nil }
        let others = ([romaji, english].compactMap { $0 } + (object["synonyms"] as? [String] ?? [])).filter { $0 != title }
        let cover = object["coverImage"] as? [String: Any]
        let studio = ((object["studios"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["name"] as? String
        let start = object["startDate"] as? [String: Any]
        let next = object["nextAiringEpisode"] as? [String: Any]
        return Listing(anilistID: id, malID: object["idMal"] as? Int, title: title, altTitles: Array(others.prefix(4)),
                       format: object["format"] as? String, episodes: object["episodes"] as? Int,
                       status: object["status"] as? String,
                       cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) },
                       studio: studio, year: start?["year"] as? Int, month: start?["month"] as? Int,
                       nextEpisode: next?["episode"] as? Int,
                       nextAiring: (next?["airingAt"] as? Int).map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }

    // MARK: Kept answers

    private static let memory = TimedCache<Page>(lifetime: 7 * 86400, limit: 40)

    private static func file(_ key: String) -> URL {
        AppFolders.caches.appending(path: "schedule/\(key).json")
    }

    private static func cached(_ key: String, lifetime: TimeInterval) -> Page? {
        if let kept = memory.value(for: key), Date.now.timeIntervalSince(kept.fetched) < lifetime { return kept }
        guard let data = try? Data(contentsOf: file(key)), let saved = try? JSONDecoder().decode(Page.self, from: data),
              Date.now.timeIntervalSince(saved.fetched) < lifetime
        else { return nil }
        memory.store(saved, for: key)
        return saved
    }

    private static func keep(_ page: Page, _ key: String) {
        memory.store(page, for: key)
        try? FileManager.default.createDirectory(at: file(key).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(page).write(to: file(key), options: .atomic)
    }
}
