import Foundation
import Observation

/// Each listing's series artwork (see `SeriesPosters`): its poster (TheTVDB's, else AniList's
/// cover; database art, there whether or not a site is) and its TheTVDB series, which tells one
/// series from another in a list. Kept on disk: art for a fortnight, "none" for three days. A
/// listing asks for its when it appears; the asks of a moment are looked up together.
@MainActor @Observable
final class SeriesPosterStore {
    static let shared = SeriesPosterStore()

    /// Known posters, series and backgrounds by normalized title: what listings read.
    private(set) var posters: [String: URL] = [:]
    private(set) var series: [String: Int] = [:]
    private(set) var fanarts: [String: URL] = [:]
    private(set) var logos: [String: URL] = [:]
    /// Titles with no database art: their listings show the site's.
    private(set) var missed: Set<String> = []
    /// Titles whose lookup took longer than `patience`: the site's art meanwhile.
    private(set) var waitedOut: Set<String> = []

    /// How long a listing waits for its database art (a placeholder) before showing the site's:
    /// one picture fading in, rather than the site's and then the series'.
    static let patience: TimeInterval = 3

    nonisolated struct Saved: Codable, Sendable {
        var poster: URL?
        var series: Int?
        var fanart: URL? = nil
        var logo: URL? = nil
        var date: Date
    }

    static let lifetime: TimeInterval = 14 * 86400
    static let missLifetime: TimeInterval = 3 * 86400
    /// ani.zip answers at a time.
    static let concurrency = 6

    @ObservationIgnored private var saved: [String: Saved] = [:]
    /// Waiting to be looked up, with its MAL id when it's known already.
    @ObservationIgnored private var pending: [String: (lookup: SeriesPosters.Lookup, malID: Int?)] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// After AniList didn't answer at all: no asking it until then.
    @ObservationIgnored private var pausedUntil: Date = .distantPast
    /// When each unanswered title was first asked for (see `patience`).
    @ObservationIgnored private var requestedAt: [String: Date] = [:]
    @ObservationIgnored private var waitTimer: Task<Void, Never>?
    @ObservationIgnored private let file: URL

    init(file: URL = AppFolders.caches.appending(path: "series-artwork.json")) {
        self.file = file
        guard let data = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([String: Saved].self, from: data)
        else { return }
        let now = Date.now
        saved = all.filter { entry in
            let known = entry.value.poster != nil || entry.value.series != nil
            return now.timeIntervalSince(entry.value.date) < (known ? Self.lifetime : Self.missLifetime)
        }
        posters = saved.compactMapValues(\.poster)
        series = saved.compactMapValues(\.series)
        fanarts = saved.compactMapValues(\.fanart)
        logos = saved.compactMapValues(\.logo)
        missed = Set(saved.filter { $0.value.poster == nil }.keys)
    }

    /// Its database art is still being looked up (and hasn't kept it waiting past `patience`):
    /// a placeholder, not the site's art about to be replaced.
    func isWaiting(for anime: Anime) -> Bool {
        let key = Anime.matchKey(anime.title)
        return !key.isEmpty && posters[key] == nil && !missed.contains(key) && !waitedOut.contains(key)
    }

    func poster(for anime: Anime) -> URL? {
        posters[Anime.matchKey(anime.title)]
    }

    /// The series' wide background, when TheTVDB has one.
    func fanart(for anime: Anime) -> URL? {
        fanarts[Anime.matchKey(anime.title)]
    }

    /// The series' name as its titles draw it, when TheTVDB has that.
    func logo(for anime: Anime) -> URL? {
        logos[Anime.matchKey(anime.title)]
    }

    /// Which series a listing is: TheTVDB's when known, else its title without its season
    /// ("Frieren Season 2" is "Frieren").
    func seriesKey(for anime: Anime) -> String {
        let key = Anime.matchKey(anime.title)
        if let id = series[key] { return "tvdb:\(id)" }
        return "title:" + SeriesGrouping.seriesKey(key)
    }

    /// Looks the show's series artwork up, with others asked for about now, unless it's known.
    /// A MAL id (the show's own, or one a search matched) saves asking AniList for it.
    func request(_ anime: Anime, malID: Int? = nil) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, saved[key] == nil, !asking.contains(key) else { return }
        if let waiting = pending[key] {
            if waiting.malID == nil, let id = malID ?? anime.malID { pending[key] = (waiting.lookup, id) }
            return
        }
        pending[key] = (SeriesPosters.Lookup(anime), malID ?? anime.malID)
        if requestedAt[key] == nil { requestedAt[key] = .now }
        startWaitTimer()
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            await flush()
        }
    }

    /// Artwork known already (a show page's): no lookup needed.
    func remember(poster: URL?, series id: Int?, for anime: Anime) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, poster != nil || id != nil else { return }
        if let poster, posters[key] != poster { posters[key] = poster }
        if let id, series[key] != id { series[key] = id }
        if poster != nil { requestedAt[key] = nil }
        saved[key] = Saved(poster: poster ?? saved[key]?.poster, series: id ?? saved[key]?.series,
                           fanart: saved[key]?.fanart, logo: saved[key]?.logo, date: .now)
        scheduleSave()
    }

    private func flush() async {
        while !pending.isEmpty {
            let batch = Array(pending.prefix(48))
            for (key, _) in batch {
                pending[key] = nil
                asking.insert(key)
            }
            // MAL ids: known, or AniList's by name (with its cover, for a show TheTVDB lacks)
            var ids: [String: Int?] = [:]
            var covers: [String: URL] = [:]
            for (key, item) in batch where item.malID != nil { ids[key] = .some(item.malID) }
            let unknown = batch.filter { $0.value.malID == nil }.map(\.value.lookup)
            if !unknown.isEmpty, Date.now >= pausedUntil {
                let found = await SeriesPosters.matches(for: unknown)
                if found.isEmpty { pausedUntil = .now + 60 } // AniList down or limiting: a minute's rest
                for (key, match) in found {
                    ids[key] = .some(match?.malID)
                    if let cover = match?.cover { covers[key] = cover }
                }
            }
            // then TheTVDB's, a few at a time
            var answers: [String: SeriesPosters.Artwork] = [:]
            await withTaskGroup(of: (String, SeriesPosters.Artwork).self) { group in
                var queue = ids.compactMap { key, id in id.map { (key, $0) } }[...]
                for (key, id) in ids where id == nil { answers[key] = SeriesPosters.Artwork() } // not on AniList
                func next() {
                    guard let (key, id) = queue.popFirst() else { return }
                    group.addTask { (key, await SeriesPosters.artwork(malID: id)) }
                }
                for _ in 0..<Self.concurrency { next() }
                for await (key, artwork) in group {
                    answers[key] = artwork
                    next()
                }
            }
            // no TheTVDB poster, MAL id known: AniList's cover (all of them in one request)
            let uncovered = answers.filter { $0.value.poster == nil && covers[$0.key] == nil }.compactMap { key, _ in ids[key] ?? nil }
            if !uncovered.isEmpty {
                let byID = await SeriesPosters.covers(malIDs: uncovered)
                for (key, id) in ids { if let id, covers[key] == nil, let cover = byID[id] { covers[key] = cover } }
            }
            for (key, _) in batch { asking.remove(key) }
            // not answered: asked again when shown again
            var newPosters = posters, newSeries = series, newFanarts = fanarts, newLogos = logos, newMissed = missed
            for (key, artwork) in answers {
                let poster = artwork.poster ?? covers[key]
                saved[key] = Saved(poster: poster, series: artwork.series, fanart: artwork.fanart, logo: artwork.logo, date: .now)
                requestedAt[key] = nil
                if let poster { newPosters[key] = poster } else { newMissed.insert(key) }
                if let id = artwork.series { newSeries[key] = id }
                if let fanart = artwork.fanart { newFanarts[key] = fanart }
                if let logo = artwork.logo { newLogos[key] = logo }
            }
            if newPosters != posters { posters = newPosters }
            if newSeries != series { series = newSeries }
            if newFanarts != fanarts { fanarts = newFanarts }
            if newLogos != logos { logos = newLogos }
            if newMissed != missed { missed = newMissed }
            if !answers.isEmpty { scheduleSave() }
        }
        flushTask = nil
    }

    /// Lets listings whose lookup is slow (AniList busy, a slow answer) show the site's art.
    private func startWaitTimer() {
        guard waitTimer == nil else { return }
        waitTimer = Task {
            while !requestedAt.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                let now = Date.now
                let late = requestedAt.filter { now.timeIntervalSince($0.value) >= Self.patience }.map(\.key)
                guard !late.isEmpty else { continue }
                for key in late { requestedAt[key] = nil }
                let unanswered = late.filter { posters[$0] == nil && !missed.contains($0) }
                if !unanswered.isEmpty { waitedOut.formUnion(unanswered) }
            }
            waitTimer = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(saved) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
