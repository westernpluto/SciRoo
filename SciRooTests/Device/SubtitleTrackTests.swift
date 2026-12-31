import AVFoundation
import Testing
import UIKit
@testable import SciRoo

/// SciRoo's subtitles as the stream's own track, as picture in picture shows them: read back from
/// the player itself, line by line, against the lines the app has.
@Suite("Subtitles in picture in picture", .serialized, .timeLimit(.minutes(4)))
struct SubtitleTrackTests {
    /// What the player shows of a track, and when.
    @MainActor final class Shown: NSObject, @preconcurrency AVPlayerItemLegibleOutputPushDelegate {
        private(set) var lines: [(time: Double, text: String)] = []
        private let output = AVPlayerItemLegibleOutput()
        private weak var item: AVPlayerItem?

        init(on item: AVPlayerItem) {
            super.init()
            output.setDelegate(self, queue: .main)
            item.add(output)
            self.item = item
        }

        func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString], nativeSampleBuffers: [Any], forItemTime itemTime: CMTime) {
            let text = strings.map(\.string).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, lines.last?.text != text { lines.append((itemTime.seconds, text)) }
        }

        func forget() { lines = [] }
    }

    @Test func linesFollowThePlayer() async throws {
        _ = await LocalStreamServer.shared.start()
        StreamRoute.addsTrackAnyway = true
        defer { StreamRoute.addsTrackAnyway = false }
        let rig = try await PlayerScenarioTests.Rig()
        rig.give = { episode, _, _ in
            let plain = rig.server.info("e\(episode)")
            return StreamInfo(master: plain.master, variants: [], referer: "", subtitles: [rig.server.lines(from: "e\(episode)")], malID: 1, source: .miruro, server: plain.server)
        }
        let model = rig.play()
        defer { model.teardown() }
        try await rig.begun()
        #expect(await waitUntil(timeout: .seconds(8)) { !model.cues.isEmpty })
        let item = try #require(model.player.currentItem)
        #expect(LocalStreamServer.trackedID(try #require((item.asset as? AVURLAsset)?.url)) != nil)
        // in the app: only SciRoo draws them
        let shown = Shown(on: item)
        try await Task.sleep(for: .seconds(1))
        #expect(!model.showsTrack && shown.lines.isEmpty)

        // in the window: the player does, on time
        model.seek(to: 20)
        model.isPictureInPictureActive = true
        #expect(await waitUntil(timeout: .seconds(14)) { shown.lines.count >= 2 }, "Nothing shown: \(rig.state)")
        for line in shown.lines {
            let number = try #require(Int(line.text.dropFirst(5)), "\(line.text)")
            #expect(abs(line.time - Double(2 + (number - 1) * 4)) < 0.15 || (line.time > Double(2 + (number - 1) * 4) && line.time < Double(5 + (number - 1) * 4)), "\(line)")
        }
        // timed differently: the player's given them afresh
        shown.forget()
        model.setSubtitleDelay(1)
        model.seek(to: 60)
        // (a line it had ready already may still come as it was)
        #expect(await waitUntil(timeout: .seconds(20)) {
            shown.lines.contains { line in Int(line.text.dropFirst(5)).map { line.time > 62 && abs(line.time - Double(3 + ($0 - 1) * 4)) < 0.15 } ?? false }
        }, "\(shown.lines)")
        model.setSubtitleDelay(0)

        // off, and back in the app: gone again
        model.isPictureInPictureActive = false
        #expect(await waitUntil(timeout: .seconds(3)) { !model.showsTrack })
        try await Task.sleep(for: .seconds(0.5))
        shown.forget()
        try await Task.sleep(for: .seconds(5))
        #expect(shown.lines.isEmpty, "\(shown.lines)")
        #expect(model.isPlaying)

        // on to the next episode while the window's up: its lines, by themselves
        model.isPictureInPictureActive = true
        model.play(at: 1)
        #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("2") })
        let next = Shown(on: try #require(model.player.currentItem))
        #expect(await waitUntil(timeout: .seconds(12)) { next.lines.contains { $0.text.hasPrefix("Line") } }, "\(rig.state)")
        model.setSubtitlesEnabled(false)
        #expect(!model.showsTrack)
        model.setSubtitlesEnabled(true)
    }

    /// Real episodes, whose streams' clocks start wherever they like.
    @Test(.enabled(if: Live.isEnabled), arguments: [("Frieren", Source.hianime), ("One Piece", .hianime), ("Dan Da Dan", .miruro), ("Bleach", .miruro)])
    func realEpisodes(show: String, source: Source) async throws {
        _ = await LocalStreamServer.shared.start()
        StreamRoute.addsTrackAnyway = true
        defer { StreamRoute.addsTrackAnyway = false }
        let found = try #require(try await Catalog.search(show, in: source).first)
        let list = try await Catalog.episodes(for: found, preferring: source)
        let info = try await Catalog.stream(for: try #require(list.episodes.first), of: list.anime, mode: .sub)
        for (index, stream) in ([info] + info.fallbacks).prefix(4).enumerated() where !stream.subtitles.isEmpty {
            let rig = try await PlayerScenarioTests.Rig { _, _, _ in stream }
            rig.anime = Anime(id: "track-\(show)-\(index)", title: show, source: source, malID: list.anime.malID)
            let model = rig.play()
            defer { model.teardown() }
            model.player.isMuted = true
            guard await waitUntil(timeout: .seconds(20), { rig.isPlaying("1") && model.cues.count > 20 }) else {
                print("TRACK \(show) \(stream.server ?? "-"): didn't play here (\(model.phase), \(model.cues.count) lines)")
                continue
            }
            let shown = Shown(on: try #require(model.player.currentItem))
            let lines = SubtitleTrackFile.spoken(model.cues)
            // somewhere with a few lines close together
            let place = try #require(zip(lines, lines.dropFirst(4)).first { $0.start > 240 && $1.start - $0.start < 16 }?.0.start)
            model.isPictureInPictureActive = true
            model.seek(to: place - 2)
            _ = await waitUntil(timeout: .seconds(28)) { shown.lines.filter { $0.time > place - 2 }.count >= 4 }
            let off = shown.lines.filter { $0.time > place - 1.5 }.compactMap { line -> Double? in
                func plain(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber } }
                return lines.filter { plain(line.text).hasPrefix(plain($0.text)) || plain(line.text).hasSuffix(plain($0.text)) }.map { line.time - $0.start - model.subtitleDelay }.min { abs($0) < abs($1) }
            }
            print("TRACK \(show) \(stream.server ?? "-"): \(shown.lines.count) shown, off by \(off.map { String(format: "%.2f", $0) }.joined(separator: " ")) s; first \(shown.lines.first?.text.prefix(40) ?? "-")")
            #expect(off.count >= 2, "\(show) \(stream.server ?? ""): \(shown.lines)")
            #expect(off.allSatisfy { abs($0) < 0.25 }, "\(show) \(stream.server ?? ""): \(off)")
        }
    }
}
