import Foundation
import Observation

/// The series covers listings show (see `SeriesArt`), kept on disk: a cover for a fortnight,
/// "AniList doesn't know it" for three days. A poster asks for its show's when it appears; the
/// asks of a moment are looked up together.
@MainActor @Observable
final class SeriesArtStore {
    static let shared = SeriesArtStore()

    /// Known covers by normalized title: what posters read.
    private(set) var covers: [String: URL] = [:]

    nonisolated struct Saved: Codable, Sendable {
        var cover: URL?
        var date: Date
    }

    static let coverLifetime: TimeInterval = 14 * 86400
    static let missLifetime: TimeInterval = 3 * 86400

    @ObservationIgnored private var saved: [String: Saved] = [:]
    @ObservationIgnored private var pending: [String: SeriesArt.Lookup] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// After AniList didn't answer at all: no asking until then.
    @ObservationIgnored private var pausedUntil: Date = .distantPast
    @ObservationIgnored private let file: URL

    init(file: URL = AppFolders.caches.appending(path: "series-art.json")) {
        self.file = file
        guard let data = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([String: Saved].self, from: data)
        else { return }
        let now = Date.now
        saved = all.filter { now.timeIntervalSince($0.value.date) < ($0.value.cover == nil ? Self.missLifetime : Self.coverLifetime) }
        covers = saved.compactMapValues(\.cover)
    }

    func cover(for anime: Anime) -> URL? {
        covers[Anime.matchKey(anime.title)]
    }

    /// Looks the show's series cover up, with others asked for about now, unless it's known.
    func request(_ anime: Anime) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, saved[key] == nil, pending[key] == nil, !asking.contains(key), Date.now >= pausedUntil else { return }
        pending[key] = SeriesArt.Lookup(anime)
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            await flush()
        }
    }

    /// A cover known already (a show page's, a search's): no lookup needed.
    func remember(_ cover: URL, for anime: Anime) {
        let key = Anime.matchKey(anime.title)
        guard !key.isEmpty, covers[key] != cover else { return }
        covers[key] = cover
        saved[key] = Saved(cover: cover, date: .now)
        scheduleSave()
    }

    private func flush() async {
        while !pending.isEmpty, Date.now >= pausedUntil {
            let lookups = Array(pending.values.prefix(48))
            for lookup in lookups {
                pending[lookup.key] = nil
                asking.insert(lookup.key)
            }
            let answer = await SeriesArt.resolve(lookups)
            for lookup in lookups { asking.remove(lookup.key) }
            // not answered: asked again when shown again; nothing answered: AniList is down or
            // limiting, so wait a minute
            if answer.isEmpty { pausedUntil = .now + 60 }
            var updated = covers
            for (key, cover) in answer {
                saved[key] = Saved(cover: cover, date: .now)
                if let cover { updated[key] = cover }
            }
            if updated != covers { covers = updated }
            if !answer.isEmpty { scheduleSave() }
        }
        pending.removeAll()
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
