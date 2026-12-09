import Foundation
import Observation

/// The series posters listings show (see `SeriesPosters`), kept on disk: a poster for a
/// fortnight, "none" for three days. A listing's poster asks for its series' when it appears; the
/// asks of a moment are looked up together.
@MainActor @Observable
final class SeriesPosterStore {
    static let shared = SeriesPosterStore()

    /// Known posters by normalized title: what listings read.
    private(set) var posters: [String: URL] = [:]

    nonisolated struct Saved: Codable, Sendable {
        var poster: URL?
        var date: Date
    }

    static let posterLifetime: TimeInterval = 14 * 86400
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
    @ObservationIgnored private let file: URL

    init(file: URL = AppFolders.caches.appending(path: "series-posters.json")) {
        self.file = file
        guard let data = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([String: Saved].self, from: data)
        else { return }
        let now = Date.now
        saved = all.filter { now.timeIntervalSince($0.value.date) < ($0.value.poster == nil ? Self.missLifetime : Self.posterLifetime) }
        posters = saved.compactMapValues(\.poster)
    }

    func poster(for anime: Anime) -> URL? {
        posters[Anime.matchKey(anime.title)]
    }

    /// Looks the show's series poster up, with others asked for about now, unless it's known.
    /// A MAL id (the show's own, or one a search matched) saves asking AniList for it.
    func request(_ anime: Anime, malID: Int? = nil) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, saved[key] == nil, !asking.contains(key) else { return }
        if let waiting = pending[key] {
            if waiting.malID == nil, let id = malID ?? anime.malID { pending[key] = (waiting.lookup, id) }
            return
        }
        pending[key] = (SeriesPosters.Lookup(anime), malID ?? anime.malID)
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            await flush()
        }
    }

    /// A poster known already (a show page's): no lookup needed.
    func remember(_ poster: URL, for anime: Anime) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, posters[key] != poster else { return }
        posters[key] = poster
        saved[key] = Saved(poster: poster, date: .now)
        scheduleSave()
    }

    private func flush() async {
        while !pending.isEmpty {
            let batch = Array(pending.prefix(48))
            for (key, _) in batch {
                pending[key] = nil
                asking.insert(key)
            }
            var ids: [String: Int?] = [:]
            for (key, item) in batch where item.malID != nil { ids[key] = .some(item.malID) }
            let unknown = batch.filter { $0.value.malID == nil }.map(\.value.lookup)
            if !unknown.isEmpty, Date.now >= pausedUntil {
                let found = await SeriesPosters.malIDs(for: unknown)
                if found.isEmpty { pausedUntil = .now + 60 } // AniList down or limiting: a minute's rest
                ids.merge(found) { first, _ in first }
            }
            // the posters, a few at a time
            var answers: [String: URL?] = [:]
            await withTaskGroup(of: (String, URL?).self) { group in
                var queue = ids.compactMap { key, id in id.map { (key, $0) } }[...]
                for (key, id) in ids where id == nil { answers[key] = .some(nil) } // not on AniList: none
                func next() {
                    guard let (key, id) = queue.popFirst() else { return }
                    group.addTask { (key, await SeriesPosters.poster(malID: id)) }
                }
                for _ in 0..<Self.concurrency { next() }
                for await (key, poster) in group {
                    answers[key] = .some(poster)
                    next()
                }
            }
            for (key, _) in batch { asking.remove(key) }
            // not answered: asked again when shown again
            var updated = posters
            for (key, poster) in answers {
                saved[key] = Saved(poster: poster, date: .now)
                if let poster { updated[key] = poster }
            }
            if updated != posters { posters = updated }
            if !answers.isEmpty { scheduleSave() }
        }
        flushTask = nil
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
