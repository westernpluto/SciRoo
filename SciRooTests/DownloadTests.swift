import Foundation
import Testing
@testable import SciRoo

@Suite("Downloads")
struct DownloadTests {
    static let variants = [360, 1080, 720].map { height in
        StreamVariant(height: height, width: 0, bandwidth: height * 4000,
                      url: URL(string: "https://cdn.example/\(height)/index.m3u8")!)
    }

    @Test func qualityFollowsThePreference() {
        #expect(DownloadPlan.variant(Self.variants, preferred: 0)?.height == 1080)    // best
        #expect(DownloadPlan.variant(Self.variants, preferred: 720)?.height == 720)
        #expect(DownloadPlan.variant(Self.variants, preferred: 480)?.height == 360)   // best under it
        #expect(DownloadPlan.variant(Self.variants, preferred: 240)?.height == 360)   // nothing under: the lowest
        #expect(DownloadPlan.variant([], preferred: 720) == nil)
    }

    @Test func hlsOrAFile() {
        func info(_ url: String, variants: [StreamVariant] = []) -> StreamInfo {
            StreamInfo(master: URL(string: url)!, variants: variants, referer: "", subtitles: [], malID: nil)
        }
        #expect(DownloadPlan.isHLS(info("https://hls.dramahot.top/p/a/master.m3u8?v=1")))
        #expect(!DownloadPlan.isHLS(info("https://cu.animeheaven.me/video.mp4?key&token")))
        #expect(!DownloadPlan.isHLS(info("https://www.animegg.org/play/445672/video.mp4?for=1")))
        #expect(DownloadPlan.isHLS(info("https://cdn.example/stream", variants: Self.variants)))
    }

    @Test func fileNamesAreSafe() {
        #expect(DownloadPaths.fileName(for: "miruro:154587#3#sub", extension: "mp4") == "miruro_154587_3_sub.mp4")
        #expect(DownloadPaths.fileName(for: "frieren-481#12.5#dub", extension: "vtt") == "frieren-481_12_5_dub.vtt")
    }

    @Test func itemsRoundTripAndResolveTheirFiles() throws {
        let show = Anime(id: "frieren-481", title: "Frieren")
        var item = DownloadItem(id: DownloadItem.id(show, "3", .sub), anime: show,
                                episode: Episode(id: "9229", number: "3"), mode: .sub, source: .hianime)
        item.kind = .file
        item.location = "frieren-481_3_sub.mp4"
        item.subtitleFile = "frieren-481_3_sub.vtt"
        item.skips = [AniSkip.Interval(kind: .opening, start: 3, end: 93)]
        item.state = .finished

        let decoded = try JSONDecoder().decode(DownloadItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
        #expect(decoded.id == "frieren-481#3#sub")
        #expect(decoded.fileURL == DownloadPaths.folder.appending(path: "frieren-481_3_sub.mp4"))
        #expect(decoded.subtitleURL?.lastPathComponent == "frieren-481_3_sub.vtt")

        // an HLS download lives where AVFoundation put it, relative to the home directory
        item.kind = .hls
        item.location = "Library/com.apple.UserManagedAssets.x/Frieren_3.movpkg"
        #expect(item.fileURL?.path().hasPrefix(NSHomeDirectory()) == true)
        #expect(item.fileURL?.lastPathComponent == "Frieren_3.movpkg")

        // SciRoo's own HLS downloads: a folder of plain files in the downloads folder
        item.kind = .stream
        item.location = "\(item.streamFolder)/index.m3u8"
        #expect(item.streamFolder == "frieren-481_3_sub.hls")
        #expect(item.fileURL == DownloadPaths.folder.appending(path: "frieren-481_3_sub.hls/index.m3u8"))
        item.state = .paused
        let paused = try JSONDecoder().decode(DownloadItem.self, from: JSONEncoder().encode(item))
        #expect(item.isPending && paused.state == .paused)
    }

    /// "The file is gone" on a finished download: `URL.path()` percent-encodes, so a folder with
    /// a space (Application Support) was looked for as "Application%20Support".
    @Test func findsFilesInFoldersWithSpaces() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Application Support \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "show_8_sub.hls/index.m3u8")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#EXTM3U\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(!FileManager.default.fileExists(atPath: file.path())) // the old check
        #expect(FileManager.default.fileExists(atPath: file.filePath))
    }

    @Test func finishedDownloadsWronglyMarkedGoneRecover() {
        let show = Anime(id: "mage-123", title: "Mage")
        var item = DownloadItem(id: DownloadItem.id(show, "8", .sub), anime: show,
                                episode: Episode(id: "8", number: "8"), mode: .sub, source: .hianime)
        item.kind = .stream
        item.state = .failed
        item.message = "The file is gone (removed to free space?)."
        #expect(!item.isRecoverable { _ in true }) // never finished: nothing to recover
        item.location = "\(item.streamFolder)/index.m3u8"
        item.bytes = 350_000_000
        #expect(item.isRecoverable { _ in true })
        #expect(!item.isRecoverable { _ in false }) // really gone
        item.state = .finished
        #expect(!item.isRecoverable { _ in true })
    }

    @Test func aPlaceholderSavedAsTheEpisodeIsSpotted() {
        let show = Anime(id: "animeheaven:ak2gr", title: "Frieren", source: .animeheaven)
        var item = DownloadItem(id: DownloadItem.id(show, "1", .sub), anime: show,
                                episode: Episode(id: "cd9a", number: "1", source: .animeheaven), mode: .sub, source: .animeheaven)
        item.state = .finished
        item.location = "frieren_1_sub.mp4"
        item.bytes = 2_391_446 // the clip AnimeHeaven sent instead
        #expect(item.isPlaceholder)
        item.bytes = 202_051_404 // the episode
        #expect(!item.isPlaceholder)
        item.bytes = 2_391_446
        item.source = .animegg
        #expect(!item.isPlaceholder) // only AnimeHeaven's
    }

    @Test func subtitlesLoadFromADownloadedFile() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "subs-\(UUID().uuidString).vtt")
        defer { try? FileManager.default.removeItem(at: file) }
        try "WEBVTT\n\n00:01.000 --> 00:03.000\nHello offline\n".write(to: file, atomically: true, encoding: .utf8)
        let cues = try await WebVTT.load(file, referer: nil)
        #expect(cues.map(\.text) == ["Hello offline"])
    }
}
