import Foundation
import Observation

/// Watch history (ani-cli's histfile) plus per-episode resume positions.
/// One instance is shared by every window, so two scenes on the inner display stay in sync.
@Observable
final class HistoryStore {
    private(set) var entries: [HistoryEntry] = []
    private(set) var progress: [String: EpisodeProgress] = [:]

    private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private struct Snapshot: Codable {
        var entries: [HistoryEntry]
        var progress: [String: EpisodeProgress]
    }

    static var defaultFileURL: URL {
        AppFolders.applicationSupport.appending(path: "history.json")
    }

    init(fileURL: URL = HistoryStore.defaultFileURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            entries = snapshot.entries.sorted { $0.updated > $1.updated }
            progress = snapshot.progress
        }
    }

    /// Most recently watched first (entries are kept in that order, so reading it costs nothing:
    /// Home and the Library read it on every redraw).
    var recent: [HistoryEntry] { entries }

    func entry(for anime: Anime) -> HistoryEntry? { entries.first { $0.anime.id == anime.id } }

    func record(_ anime: Anime, episode: Episode, mode: AudioMode) {
        var anime = anime
        // keep artwork learned from an earlier listing (a window opened from a link has none)
        if anime.poster == nil { anime.poster = entry(for: anime)?.anime.poster }
        let entry = HistoryEntry(anime: anime, lastEpisode: episode.number, mode: mode, updated: .now,
                                 chosenSource: self.entry(for: anime)?.chosenSource)
        if let index = entries.firstIndex(where: { $0.anime.id == anime.id }) {
            if index == 0 {
                entries[0] = entry
            } else {
                entries.remove(at: index)
                entries.insert(entry, at: 0)
            }
        } else {
            entries.insert(entry, at: 0)
        }
        scheduleSave()
    }

    /// Remembers the source you picked for a show you've watched.
    /// The cover a show is listed with (a series' own, the same for every season).
    func setPoster(_ poster: URL, for anime: Anime) {
        guard let index = entries.firstIndex(where: { $0.anime.id == anime.id }),
              entries[index].anime.poster != poster
        else { return }
        entries[index].anime.poster = poster
        scheduleSave()
    }

    func setChosenSource(_ source: Source?, for anime: Anime) {
        guard let index = entries.firstIndex(where: { $0.anime.id == anime.id }),
              entries[index].chosenSource != source
        else { return }
        entries[index].chosenSource = source
        scheduleSave()
    }

    func progress(for anime: Anime, episode: Episode) -> EpisodeProgress? {
        progress[Self.key(anime, episode)]
    }

    func updateProgress(for anime: Anime, episode: Episode, position: Double, duration: Double) {
        guard position.isFinite, duration.isFinite, duration > 0 else { return }
        progress[Self.key(anime, episode)] = EpisodeProgress(position: position, duration: duration)
        scheduleSave()
    }

    func remove(_ anime: Anime) {
        entries.removeAll { $0.anime.id == anime.id }
        progress = progress.filter { !$0.key.hasPrefix(anime.id + "#") }
        scheduleSave()
    }

    func clear() {
        entries.removeAll()
        progress.removeAll()
        scheduleSave()
    }

    /// Writes immediately (called when the app goes to the background).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        let snapshot = Snapshot(entries: entries, progress: progress)
        let url = fileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic])
        } catch {
            // History is a convenience; never interrupt playback over it.
        }
    }

    /// At most one write every few seconds: playback reports progress continuously, and each
    /// write encodes the whole history. A pending save picks up every change made before it
    /// runs; closing the player and leaving the app save at once.
    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private static func key(_ anime: Anime, _ episode: Episode) -> String { "\(anime.id)#\(episode.number)" }
}
