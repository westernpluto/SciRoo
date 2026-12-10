import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif
import Testing
@testable import SciRoo

/// The things a person notices, checked across many real shows rather than a handful: a show
/// listed twice, a season missing from its page, a movie with no way back to its series, gaps
/// and duplicates in an episode list, leftover markup, art the wrong shape. TheTVDB (it files a
/// show's seasons, and many of its movies, under one series) is the yardstick for "the same
/// show". Each audit is a row in the live report listing what it found; anything found fails
/// the test. A check AniList was too busy to answer (30 requests a minute) is noted, not failed.
@Suite("Audit: what a person would notice", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(20)))
struct AuditTests {
    /// Franchises that have tripped the app up before, and ones shaped the same way: long
    /// runners with movies, sequels with new names, ONA series, arcs as seasons.
    static let franchises: [(query: String, malID: Int)] = [
        ("one piece", 21), ("frieren", 52991), ("eminence in shadow", 48316), ("cyberpunk edgerunners", 42310),
        ("attack on titan", 16498), ("jujutsu kaisen", 40748), ("demon slayer", 38000), ("my hero academia", 31964),
        ("re zero", 31240), ("mob psycho", 32182), ("spy x family", 50265), ("chainsaw man", 44511),
        ("solo leveling", 52299), ("kaiju no 8", 52588), ("apothecary diaries", 54492), ("naruto", 20),
        ("dragon ball", 223), ("vinland saga", 37521), ("dr stone", 38691), ("black clover", 34572),
    ]

    // MARK: Search: each show once

    @Test func searchListsEachShowOnce() async throws {
        let audit = Audit("Search", "each show once, titled as the series")
        for (query, _) in Self.franchises {
            await AniListPace.wait()
            async let index = SeriesGrouping.index(for: query)
            var lists: [[Anime]] = []
            for source in [Source.hianime, .animeheaven, .animegg] {
                if let list = try? await Catalog.search(query, in: source) { lists.append(list) }
            }
            guard let index = await index else {
                audit.unchecked("“\(query)”: AniList busy")
                continue
            }
            // grouped as the app groups them once every result's TheTVDB series is in
            let results = Catalog.merge(lists)
            let tvdb = await Self.tvdbSeries(of: results, index: index)
            let hits = SeriesGrouping.group(results, index: index, query: query,
                                            tvdb: { tvdb[Anime.matchKey($0.title)] })
            audit.checked += 1
            // the same show twice: two cards whose TheTVDB series is one
            var seen: [Int: String] = [:]
            for hit in hits.prefix(12) {
                guard let id = tvdb[Anime.matchKey(hit.face.title)] else { continue }
                if let first = seen[id] {
                    audit.found("“\(query)”: “\(first)” and “\(hit.title)” are one show (TheTVDB \(id))")
                } else {
                    seen[id] = hit.title
                }
            }
            // a card titled by a season or a site's tag ("(TV)"), for a search that names none
            if !SeriesHit.namesASeason(query) {
                for hit in hits.prefix(6) where SeriesFolding.seriesTitle(hit.title) != hit.title {
                    audit.found("“\(query)”: a card titled “\(hit.title)”")
                }
            }
        }
        audit.finish()
    }

    /// Each result's TheTVDB series by its normalized title, looked up as the app does: by the
    /// MAL id AniList matched with the search, else by its name.
    static func tvdbSeries(of results: [Anime], index: SeriesIndex) async -> [String: Int] {
        var ids: [String: Int] = [:]
        var unknown: [SeriesPosters.Lookup] = []
        for anime in results {
            let key = Anime.matchKey(anime.title)
            if let id = SeriesGrouping.show(for: anime, keys: anime.matchKeys, in: index)?.malID ?? anime.malID {
                ids[key] = id
            } else {
                unknown.append(SeriesPosters.Lookup(anime))
            }
        }
        if !unknown.isEmpty {
            await AniListPace.wait()
            for (key, match) in await SeriesPosters.matches(for: unknown) { if let id = match?.malID { ids[key] = id } }
        }
        var series: [String: Int] = [:]
        await withTaskGroup(of: (String, Int?).self) { group in
            for (key, malID) in ids { group.addTask { (key, await EpisodeGuide.guide(malID: malID)?.tvdbID) } }
            for await (key, id) in group { if let id { series[key] = id } }
        }
        return series
    }

    // MARK: Show pages: every season there, a way back from a movie

    @Test func showPagesHoldTheirWholeSeries() async throws {
        let audit = Audit("Show pages", "every season of the series, in order; movies lead back")
        for (query, malID) in Self.franchises {
            await AniListPace.wait()
            guard let info = await ShowInfoProvider.info(malID: malID) else {
                audit.unchecked("\(query): AniList busy")
                continue
            }
            audit.checked += 1
            let entries = info.seasons + info.related
            let ids = entries.map(\.anilistID)
            if Set(ids).count != ids.count { audit.found("\(info.title): an entry listed twice") }
            if !entries.contains(where: { $0.malID == malID }) { audit.found("\(info.title): not among its own seasons or movies") }
            let starts = info.seasons.map { ($0.year ?? 9999) * 100 + ($0.month ?? 13) }
            if starts != starts.sorted() { audit.found("\(info.title): seasons out of order") }
            if info.seasons.contains(where: { !$0.isSeason }) { audit.found("\(info.title): a movie or special among its seasons") }

            // every season TheTVDB files under the same series (its specials, season 0, aside)
            // is on the page
            guard let tvdb = await EpisodeGuide.guide(malID: malID)?.tvdbID,
                  let index = await SeriesGrouping.index(for: query) else { continue }
            var onPage = Set(entries.compactMap(\.malID))
            for show in index.shows where show.isSeason {
                guard let other = show.malID, !onPage.contains(other),
                      let guide = await EpisodeGuide.guide(malID: other), guide.tvdbID == tvdb,
                      (guide.tvdbSeason ?? 1) >= 1 else { continue }
                // a walk AniList cut short isn't kept: walked again, it's whole or it's busy
                await AniListPace.wait()
                if let again = await ShowInfoProvider.info(malID: malID) {
                    onPage = Set((again.seasons + again.related).compactMap(\.malID))
                    if onPage.contains(other) {
                        audit.unchecked("\(info.title): AniList busy on the first walk")
                        continue
                    }
                }
                audit.found("\(info.title): a season of the same show (TheTVDB \(tvdb) season \(guide.tvdbSeason ?? 0), MAL \(other)) isn't on its page")
            }

            // a movie opened on its own (from search or the schedule) still leads to its series
            if !info.seasons.isEmpty, let movie = info.movies.first(where: { $0.malID != malID }), let movieID = movie.malID {
                await AniListPace.wait()
                if let page = await ShowInfoProvider.info(malID: movieID), page.seasons.isEmpty {
                    audit.found("\(movie.title): its page has no way to \(info.title)")
                }
            }
        }
        audit.finish()
    }

    // MARK: Episodes: complete, unique, clean

    @Test func episodeListsAreWholeAndClean() async throws {
        let audit = Audit("Episodes", "unique, no gaps against the guide, clean titles; movies one, unreleased none")
        for (query, malID) in Self.franchises.prefix(14) {
            await AniListPace.wait()
            guard let info = await ShowInfoProvider.info(malID: malID),
                  let entry = (info.seasons + info.related).first(where: { $0.malID == malID }) else {
                audit.unchecked("\(query): AniList busy")
                continue
            }
            guard let show = await Catalog.findShow(entry) else {
                audit.unchecked("\(info.title): on no source")
                continue
            }
            guard let list = try? await Catalog.episodes(for: show, fresh: true).episodes else {
                audit.unchecked("\(info.title): its source didn't answer")
                continue
            }
            audit.checked += 1
            let listIDs = list.map(\.listID)
            if Set(listIDs).count != listIDs.count { audit.found("\(info.title): an episode listed twice (blank cells)") }
            let numbers = Set(list.compactMap(\.integerNumber))
            if let last = numbers.max(), last > 1 {
                let missing = (1...last).filter { !numbers.contains($0) }
                if !missing.isEmpty {
                    audit.found("\(info.title): episodes missing (\(missing.prefix(5).map(String.init).joined(separator: ", "))\(missing.count > 5 ? ", … \(missing.count) in all" : ""))")
                }
            }
            if let guide = await EpisodeGuide.guide(malID: malID), !guide.entries.isEmpty {
                let aired = guide.aired(by: EpisodeGuide.today).count
                if (numbers.max() ?? 0) + 2 < aired { audit.found("\(info.title): \(numbers.max() ?? 0) episodes listed of \(aired) aired") }
            }
            for episode in list {
                let text = [episode.title, episode.overview].compactMap { $0 }.joined(separator: " ")
                if let mark = ["`", "&amp;", "&#", "<br", "<i>", "(Source:"].first(where: { text.contains($0) }) {
                    audit.found("\(info.title) \(episode.number): “\(mark)” left in its text")
                    break
                }
            }
        }
        // a movie lists one episode; a show not out yet lists none
        await AniListPace.wait()
        if let movie = await ShowInfoProvider.info(malID: 48561), movie.format == "MOVIE",
           let entry = (movie.seasons + movie.related).first(where: { $0.malID == 48561 }),
           let show = await Catalog.findShow(entry), let list = try? await Catalog.episodes(for: show).episodes {
            audit.checked += 1
            if list.count != 1 { audit.found("\(movie.title) (a movie) lists \(list.count) episodes") }
        }
        if let upcoming = await ShowInfoProvider.info(malID: 57584), upcoming.status == "NOT_YET_RELEASED" {
            audit.checked += 1
            if !upcoming.isUnreleased(today: EpisodeGuide.today) { audit.found("\(upcoming.title) isn't out yet, but would list episodes") }
        }
        audit.finish()
    }

    // MARK: Browse: each show once, by the series' name

    @Test func browseListsEachShowOnce() async throws {
        let audit = Audit("Browse", "each show once per list, titled as the series")
        await AniListPace.wait()
        let feed = try await Discover.home()
        var lists: [(String, [BrowseItem])] = feed.sections.map { ($0.title, $0.items) }
        for category in [BrowseCategory.popular, .thisSeason, .genre("Action")] {
            await AniListPace.wait()
            if let page = try? await Discover.page(category, page: 1) { lists.append((category.title, page.items)) }
        }
        // every listing's TheTVDB series, as the app looks it up (by its MAL id, from AniList)
        let all = Array(Set(lists.flatMap { $0.1.map(\.anime) }))
        var tvdb: [String: Int] = [:]
        await withTaskGroup(of: (String, Int?).self) { group in
            for anime in all {
                guard let id = anime.malID else { continue }
                group.addTask { (Anime.matchKey(anime.title), await SeriesPosters.artwork(malID: id).series) }
            }
            for await (key, series) in group { if let series { tvdb[key] = series } }
        }
        func series(_ anime: Anime) -> String {
            let key = Anime.matchKey(anime.title)
            return tvdb[key].map { "tvdb:\($0)" } ?? "title:" + SeriesGrouping.seriesKey(key)
        }
        for (name, items) in lists {
            audit.checked += 1
            let folded = SeriesFolding.fold(items, series: series)
            var seen: [String: String] = [:]
            for item in folded {
                let shown = item.seriesTitle ?? item.anime.title
                let key = series(item.anime)
                if let first = seen[key] { audit.found("\(name): “\(first)” and “\(shown)” are one show") } else { seen[key] = shown }
                if SeriesFolding.seriesTitle(shown) != shown { audit.found("\(name): a card titled by a season (“\(shown)”)") }
            }
        }
        audit.finish()
    }

    // MARK: Art: the right shape, there

    @Test func artIsTheRightShape() async throws {
        let audit = Audit("Art", "posters poster-shaped, backgrounds and stills wide, all reachable")
        for (query, malID) in Self.franchises.prefix(12) {
            guard let guide = await EpisodeGuide.guide(malID: malID) else {
                audit.unchecked("\(query): no guide")
                continue
            }
            audit.checked += 1
            if let poster = guide.art?.poster {
                await audit.shape(of: poster, "\(query): TheTVDB poster", within: 0.6...0.78)
                await audit.shape(of: SeriesPosters.thumbnail(poster), "\(query): TheTVDB poster (small)", within: 0.6...0.78)
            }
            if let fanart = guide.art?.fanart { await audit.shape(of: fanart, "\(query): TheTVDB background", within: 1.5...1.95) }
            if let still = guide.entries.first(where: { $0.image != nil })?.image {
                await audit.shape(of: still, "\(query): an episode still", within: 1.3...1.95)
            }
            if let cover = ShowInfoProvider.cached(malID: malID)?.cover {
                await audit.shape(of: cover, "\(query): AniList cover", within: 0.6...0.78)
            }
        }
        audit.finish()
    }

    // MARK: Audio: Sub is the original audio, Dub the English

    /// Shows with dubs, each source's Sub and Dub of episode 1: neither is only the other's
    /// audio, a stream with several audio tracks has the one each mode plays, and Sub and Dub
    /// aren't one stream the app couldn't tell apart (Sasaki and Peeps Season 2's dub stream
    /// carries both tracks and defaults to English: Sub played English until the player chose).
    @Test func subAndDubPlayWhatTheySay() async throws {
        let audit = Audit("Audio", "Sub plays the original audio, Dub the English, on each source; Sub's subtitles show")
        let shows = ["Sasaki and Peeps Season 2", "Frieren", "Solo Leveling", "Dandadan", "Spy x Family", "Kaiju No. 8"]
        for query in shows {
            let results = (try? await Catalog.search(query, in: .hianime)) ?? []
            guard let show = results.first(where: { Anime.matchKey($0.title) == Anime.matchKey(query) }) ?? results.first,
                  let first = try? await Catalog.episodes(for: show).episodes.first
            else {
                audit.unchecked("\(query): not found")
                continue
            }
            for source in Source.allCases where source.hasDub {
                var played: [AudioMode: (master: URL, audio: [AudioLanguage.Track])] = [:]
                for mode in AudioMode.allCases {
                    guard let result = try? await Catalog.stream(on: source, for: first, of: show, mode: mode) else { continue }
                    let audio = await Self.declaredAudio(of: result.info)
                    played[mode] = (result.info.master, audio)
                    // the subtitles that come on with Sub: they load, and they're dialogue
                    if mode == .sub, !result.info.subtitles.isEmpty {
                        let info = result.info
                        let referers: [String?] = [info.referer.isEmpty ? nil : info.referer,
                                                   SiteAddress.current(for: info.source).absoluteString, nil]
                        let found = await Subtitles.choose(info.subtitles) { await Subtitles.load($0.url, referers: referers) }
                        if found == nil {
                            audit.found("\(show.title) on \(source.name): Sub's \(info.subtitles.count) subtitle tracks don't load")
                        } else if let found, Subtitles.isSparse(found.cues) {
                            audit.found("\(show.title) on \(source.name): Sub's subtitles are signs only (\(found.track.label), \(found.cues.count) lines)")
                        }
                    }
                    let names = audio.map { $0.name ?? $0.language ?? "?" }.joined(separator: ", ")
                    if AudioLanguage.contradicts(audio, mode: mode) {
                        audit.found("\(show.title) on \(source.name): \(mode.label) is only the other audio (\(names))")
                    } else if audio.count > 1, AudioLanguage.pick(audio, for: mode) == nil {
                        audit.found("\(show.title) on \(source.name): \(mode.label) has no track of its own among \(names)")
                    }
                }
                guard let sub = played[.sub], let dub = played[.dub] else {
                    audit.unchecked("\(show.title) on \(source.name): not both")
                    continue
                }
                audit.checked += 1
                if sub.master == dub.master, sub.audio.count < 2 {
                    audit.found("\(show.title) on \(source.name): Sub and Dub are one stream, its audio not told apart")
                }
            }
        }
        audit.finish()
    }

    /// The audio tracks a stream's master playlist declares (none for a file, or audio inside
    /// the video).
    static func declaredAudio(of info: StreamInfo) async -> [AudioLanguage.Track] {
        guard DownloadPlan.isHLS(info) else { return [] }
        let headers = info.origin.map { ["Origin": $0] } ?? [:]
        guard let (playlist, url) = try? await ProviderHTTP.fetch(info.master, referer: info.referer, headers: headers) else { return [] }
        return HLSMasterPlaylist.parse(playlist, baseURL: url).audio
    }

    // MARK: Schedule

    @Test func scheduleIsSane() async throws {
        let audit = Audit("Schedule", "no duplicates, times this week, shows findable")
        await AniListPace.wait()
        let airing = try await AnimeSchedule.airing()
        audit.checked += 1
        if Set(airing.map(\.id)).count != airing.count { audit.found("a show listed twice this week") }
        // what This Week shows: each show once, under the weekday it next airs, within the week
        let now = Date.now
        let days = AnimeSchedule.week(airing, now: now)
        let shown = days.flatMap(\.listings)
        if Set(shown.map(\.id)).count != shown.count { audit.found("This Week: a show under two days") }
        for day in days {
            for listing in day.listings {
                guard let next = listing.nextAiring else {
                    audit.found("This Week: \(listing.title) with no next episode")
                    continue
                }
                if next.timeIntervalSince(now) > 7 * 86400 || next < now.addingTimeInterval(-3600) {
                    audit.found("This Week: \(listing.title) next airs \(next.formatted())")
                }
                if Calendar.current.component(.weekday, from: next) != day.weekday {
                    audit.found("This Week: \(listing.title) under the wrong day")
                }
            }
        }
        // the most popular few, found on the sources (what a tap does)
        for listing in airing.prefix(5) {
            audit.checked += 1
            if await Catalog.findShow(listing.entry) == nil, listing.malID == nil {
                audit.found("\(listing.title): on no source, and no MAL id to play it by")
            }
        }
        await AniListPace.wait()
        let current = AnimeSchedule.Season.of(.now)
        let season = try await AnimeSchedule.season(current.season, year: current.year)
        audit.checked += 1
        if Set(season.listings.map(\.id)).count != season.listings.count { audit.found("\(current.season.label): a show listed twice") }
        if season.listings.contains(where: { $0.cover == nil }) { audit.found("\(current.season.label): a show without art") }
        audit.finish()
    }
}

// MARK: - Support

/// One audit's findings, recorded as a row of the live report.
final class Audit: @unchecked Sendable {
    let area: String
    let name: String
    var checked = 0
    private(set) var findings: [String] = []
    private(set) var skipped: [String] = []
    private let start = ContinuousClock.now

    init(_ area: String, _ name: String) {
        self.area = "Audit · \(area)"
        self.name = name
    }

    func found(_ finding: String) {
        findings.append(finding)
        print("SCIROO-AUDIT \(area): \(finding)")
    }

    func unchecked(_ reason: String) { skipped.append(reason) }

    /// An image's shape (width ÷ height) from its first bytes, and that it's there at all.
    func shape(of url: URL, _ what: String, within range: ClosedRange<Double>) async {
        guard let size = await ImageSize.fetch(url) else {
            found("\(what): not reachable (\(url.lastPathComponent))")
            return
        }
        let ratio = Double(size.width) / Double(max(size.height, 1))
        if !range.contains(ratio) { found("\(what): \(size.width)×\(size.height), not the right shape") }
    }

    func finish() {
        let seconds = (ContinuousClock.now - start).inSeconds
        let notes = skipped.isEmpty ? "" : "; ⚠️ unchecked: " + skipped.prefix(4).joined(separator: "; ") + (skipped.count > 4 ? " …" : "")
        let detail = findings.isEmpty
            ? "nothing found in \(checked) checked\(notes)"
            : "\(findings.count) found in \(checked) checked: " + findings.prefix(8).joined(separator: "; ") + (findings.count > 8 ? " …" : "") + notes
        LiveReport.shared.record(.init(area: area, step: name, ok: findings.isEmpty, seconds: seconds, detail: detail))
        for finding in findings { Issue.record(Comment(rawValue: "\(area): \(finding)")) }
    }
}

/// Spaces audits' AniList requests (30 a minute while it's busy): a wait whenever it said few
/// are left, or "too many".
enum AniListPace {
    static func wait() async {
        let blocked = AniListGate.shared.blockedUntil.timeIntervalSinceNow
        if blocked > 0 { try? await Task.sleep(for: .seconds(blocked + 1)) }
        if AniListGate.shared.reserveReached { try? await Task.sleep(for: .seconds(30)) }
    }
}

/// An image's pixel size, read from the start of the file (JPEG, PNG, WebP).
enum ImageSize {
    static func fetch(_ url: URL) async -> (width: Int, height: Int)? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        request.setValue(SafariHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
        else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data)
        func be16(_ i: Int) -> Int { Int(bytes[i]) << 8 | Int(bytes[i + 1]) }
        func be32(_ i: Int) -> Int { be16(i) << 16 | be16(i + 2) }
        func le16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func le24(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 }
        guard bytes.count > 30 else { return nil }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (be32(16), be32(20)) } // PNG IHDR
        if bytes.starts(with: [0xFF, 0xD8]) { // JPEG: the first start-of-frame marker
            var i = 2
            while i + 9 < bytes.count {
                guard bytes[i] == 0xFF else { i += 1; continue }
                let marker = bytes[i + 1]
                if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) { return (be16(i + 7), be16(i + 5)) }
                i += 2 + be16(i + 2)
            }
            return nil
        }
        if bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8) {
            switch String(decoding: bytes[12..<16], as: UTF8.self) {
            case "VP8X": return (le24(24) + 1, le24(27) + 1)
            case "VP8 ": return (le16(26) & 0x3FFF, le16(28) & 0x3FFF)
            case "VP8L":
                let b = bytes[21..<25].map(Int.init)
                return (1 + (b[0] | (b[1] & 0x3F) << 8), 1 + ((b[1] >> 6) | b[2] << 2 | (b[3] & 0x0F) << 10))
            default: return nil
            }
        }
        return nil
    }
}
