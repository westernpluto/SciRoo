import Foundation

/// One downloaded (or downloading) episode.
nonisolated struct DownloadItem: Codable, Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        /// An HLS stream saved by AVFoundation as a .movpkg (downloads from before SciRoo's own
        /// downloader; they still play).
        case hls
        /// An MP4 file.
        case file
        /// An HLS stream saved by SciRoo's own downloader as plain files in a folder of its own,
        /// played offline through `LocalStreamServer`.
        case stream
    }
    nonisolated enum State: String, Codable, Sendable {
        /// Waiting for the downloads before it (one runs at a time).
        case queued
        case downloading
        /// Stopped by you; it carries on from where it was.
        case paused
        case finished
        case failed
    }

    let id: String
    var anime: Anime
    var episode: Episode
    var mode: AudioMode
    var source: Source
    var kind: Kind = .file
    var state: State = .queued
    var progress: Double = 0
    var message: String?
    /// HLS: the .movpkg's path relative to the home directory (the container moves between
    /// installs, so absolute paths go stale); files: the name in the downloads folder;
    /// streams: the playlist to open, within the downloads folder ("show_3_sub.hls/index.m3u8").
    var location: String?
    var subtitleFile: String?
    var skips: [AniSkip.Interval] = []
    var bytes: Int64 = 0
    var added: Date = .now

    static func id(_ anime: Anime, _ number: String, _ mode: AudioMode) -> String {
        "\(anime.id)#\(number)#\(mode.rawValue)"
    }

    var fileURL: URL? {
        guard let location else { return nil }
        switch kind {
        case .hls: return URL(fileURLWithPath: NSHomeDirectory()).appending(path: location)
        case .file, .stream: return DownloadPaths.folder.appending(path: location)
        }
    }

    var subtitleURL: URL? { subtitleFile.map { DownloadPaths.folder.appending(path: $0) } }

    /// Not done yet, and not given up on: waiting, under way or paused.
    var isPending: Bool { state == .queued || state == .downloading || state == .paused }

    /// A stream download's folder (its playlists and segments), in the downloads folder.
    var streamFolder: String { DownloadPaths.fileName(for: id, extension: "hls") }

    /// Marked failed, but it had finished and its file's still there: it's finished. (Finished
    /// downloads were once wrongly marked gone: their check misread "Application Support".)
    func isRecoverable(fileExists: (URL) -> Bool) -> Bool {
        state == .failed && location != nil && bytes > 0 && fileURL.map(fileExists) == true
    }

    /// AnimeHeaven's clip for scrapers saved where the episode should be (2.4 MB, 15 seconds:
    /// what it sent from 2026-12-13 until the app stopped picking it up). An episode is
    /// tens of megabytes at the least.
    var isPlaceholder: Bool {
        source == .animeheaven && kind == .file && state == .finished && bytes > 0 && bytes < 4_000_000
    }
}

extension URL {
    /// The path as the file system has it, for FileManager. (`path()` percent-encodes it:
    /// "Application Support" comes out as "Application%20Support", which isn't there.)
    nonisolated var filePath: String { path(percentEncoded: false) }
}

nonisolated struct DownloadedShow: Identifiable, Sendable {
    let anime: Anime
    let items: [DownloadItem]
    var id: String { anime.id }
}

nonisolated enum DownloadPaths {
    /// Application Support/Downloads (backed up? no: excluded below; it's re-downloadable).
    static var folder: URL { AppFolders.applicationSupport.appending(path: "Downloads") }
    static var catalog: URL { AppFolders.applicationSupport.appending(path: "downloads.json") }

    /// A file name for an item id ("frieren-481#3#sub" → "frieren-481_3_sub.mp4").
    static func fileName(for id: String, extension ext: String) -> String {
        let safe = String(id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
        return "\(safe).\(ext)"
    }

    /// Bytes in a file or a folder (an HLS download is a .movpkg folder).
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        if (try? url.resourceValues(forKeys: keys))?.isDirectory != true {
            return Int64((try? url.resourceValues(forKeys: keys))?.fileSize ?? 0)
        }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
}

/// How a download is made, decided from the stream (pure, covered by unit tests).
nonisolated enum DownloadPlan {
    /// The quality to download: the best at or under `preferred` (0: the best), else the lowest.
    static func variant(_ variants: [StreamVariant], preferred: Int) -> StreamVariant? {
        let sorted = variants.sorted { $0.height > $1.height }
        guard preferred > 0 else { return sorted.first }
        return sorted.first { $0.height > 0 && $0.height <= preferred } ?? sorted.last
    }

    static func isHLS(_ info: StreamInfo) -> Bool {
        info.master.pathExtension.lowercased() == "m3u8" || info.master.absoluteString.contains(".m3u8")
            || info.variants.contains { $0.url.pathExtension.lowercased() == "m3u8" }
    }
}

/// How long a download has to go, in words.
nonisolated enum DownloadTime {
    static func left(_ seconds: Double) -> String {
        switch seconds {
        case ..<60: return "under a minute left"
        case ..<3600: return "\(Int((seconds / 60).rounded(.up))) min left"
        default:
            let minutes = Int((seconds / 60).rounded(.up))
            return "\(minutes / 60) h \(minutes % 60) min left"
        }
    }
}
