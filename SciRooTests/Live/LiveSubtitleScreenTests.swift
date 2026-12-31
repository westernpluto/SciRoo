import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// Real episodes in the app's own player screen, at the moments their subtitles are busiest and
/// a few ordinary ones. For each, it says when the picture's up (`N.ready`, with the lines that
/// should be on it) and waits for whoever's watching the simulator to take its picture
/// (`N.done`): `SCIROO_SHOTS_DIR` is the folder they share.
@Suite("Live: subtitles on screen", .serialized, .enabled(if: Live.environment["SCIROO_SHOTS_DIR"] != nil), .timeLimit(.minutes(10)))
struct LiveSubtitleScreenTests {
    @Test func theBusiestMoments() async throws {
        let folder = URL(filePath: Live.environment["SCIROO_SHOTS_DIR"]!, directoryHint: .isDirectory)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "shots-\(UUID().uuidString).json"))
        var shot = 0
        for (query, number, moment) in LiveSubtitleTests.asked {
            await softStep("On screen", "\(query), episode \(number)") {
                guard let found = try await Catalog.search(query, in: LiveSubtitleTests.source).first else { throw LiveFailure("not found") }
                let list = try await Catalog.episodes(for: found, preferring: LiveSubtitleTests.source)
                let index = list.episodes.firstIndex { $0.number == String(number) } ?? 0
                let request = PlayerRequest(anime: list.anime, episodes: list.episodes, startIndex: index, mode: .sub)
                let model = PlayerSessions.attach(request, history: history)
                model.player.isMuted = true
                let window = UIWindow(windowScene: scene)
                window.rootViewController = UIHostingController(rootView: PlayerScreen(request: request, history: history))
                window.makeKeyAndVisible()
                defer {
                    PlayerSessions.end(request)
                    window.isHidden = true
                    window.rootViewController = nil
                }
                guard await waitUntil(timeout: .seconds(45), { model.phase == .playing && model.isPlaying && model.currentTime > 1 }),
                      let info = model.stream
                else { throw LiveFailure("didn't play: \(model.phase)") }
                guard !info.source.burnsInSubtitles else { throw LiveKnownLimit(description: "from \(info.source.name): its subtitles are in the picture") }
                let cues = await Subtitles.find(for: info).cues
                // the styled file, when there is one, in place of a converted one
                await waitUntil(timeout: .seconds(8)) { model.assRenderer != nil }
                var taken = 0
                // none listed: they may be part of the picture, which is for whoever's looking to say
                for moment in moment.map({ [$0] }) ?? (cues.isEmpty ? [300, 620] : Self.moments(in: cues)) {
                    model.seek(to: moment)
                    guard await waitUntil(timeout: .seconds(25), { model.isPlaying && !model.isBuffering && model.currentTime > moment + 0.3 && (model.caption != nil || cues.isEmpty) })
                    else { continue }
                    if model.controlsVisible { model.toggleControls() }
                    try? await Task.sleep(for: .milliseconds(450))
                    model.player.pause()
                    try? await Task.sleep(for: .milliseconds(100))
                    if model.controlsVisible { model.toggleControls() } // pausing brings them back
                    try? await Task.sleep(for: .milliseconds(500))
                    shot += 1
                    let label = "\(Anime.matchKey(query)) \(number) \(TimeFormat.string(model.player.currentTime().seconds))"
                    try? "\(label)\n\(model.caption ?? "")".write(to: folder.appending(path: "\(shot).ready"), atomically: true, encoding: .utf8)
                    let done = folder.appending(path: "\(shot).done").filePath
                    if await waitUntil(timeout: .seconds(15), { FileManager.default.fileExists(atPath: done) }) { taken += 1 }
                    model.player.play()
                }
                return "\(info.source.name), \(cues.count) lines, \(model.assRenderer != nil ? "styled" : "plain"), \(taken) pictures"
            } detail: { $0 }
        }
        try? "".write(to: folder.appending(path: "end"), atomically: true, encoding: .utf8)
    }

    /// Where the most is on screen at once (a minute apart at least), then a line in italics, a
    /// line of two rows and a plain one.
    private static func moments(in cues: [WebVTT.Cue]) -> [Double] {
        var chosen: [Double] = []
        func take(_ time: Double) { if !chosen.contains(where: { abs($0 - time) < 60 }) { chosen.append(time) } }
        let starts = cues.filter { $0.end - $0.start > 1.4 }.map(\.start)
        let busiest = starts.map { start -> (start: Double, weight: Int) in
            let up = WebVTT.active(at: start + 0.5, in: cues)
            return (start, up.reduce(0) { $0 + $1.text.count } + (up.contains(where: \.look.isCrowded) ? 1000 : 0) + up.count * 40)
        }.sorted { ($1.weight, $0.start) < ($0.weight, $1.start) }
        for moment in busiest where chosen.count < 3 { take(moment.start) }
        if let italic = cues.first(where: { $0.look.italic && $0.end - $0.start > 1.4 }) { take(italic.start) }
        if let plain = cues.first(where: { $0.start > 200 && $0.look == .standard && $0.end - $0.start > 1.4 }) { take(plain.start) }
        return chosen.sorted()
    }
}
