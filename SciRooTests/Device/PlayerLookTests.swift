import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// Pictures of the player in every state, at the iPhone Duo's sizes, for looking at (nothing's
/// compared): with `SCIROO_SNAPSHOT_DIR` set.
@Suite("Player pictures", .serialized, .enabled(if: Snapshots.directory != nil), .timeLimit(.minutes(5)))
struct PlayerLookTests {
    /// A stand-in still.
    private static func still(_ number: Int) throws -> URL {
        let size = CGSize(width: 640, height: 360), hue = CGFloat(number) * 0.17
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.9, alpha: 1).cgColor,
                          UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 640, y: 360), options: [])
        }
        let url = URL.temporaryDirectory.appending(path: "still-\(number).png")
        try image.pngData()!.write(to: url)
        return url
    }

    @Test func everyState() async throws {
        let rig = try await PlayerScenarioTests.Rig()
        let titles = ["The Journey’s End", "It Didn’t Have to Be Magic…", "Killing Magic", "The Land Where Souls Rest", "Phantoms of the Dead"]
        rig.anime = Anime(id: "look", title: "Frieren: Beyond Journey’s End", source: .miruro, malID: 1)
        rig.episodes = try (1...5).map {
            Episode(id: "\($0)", number: "\($0)", source: .miruro, title: titles[$0 - 1], thumbnail: try Self.still($0),
                    overview: "After the party of heroes defeats the Demon King, they go back to their separate, quiet lives.", runtime: 24)
        }
        rig.supplyInUse.skips = { _, _ in [AniSkip.Interval(kind: .opening, start: 20, end: 45), AniSkip.Interval(kind: .ending, start: 125, end: 150)] }
        rig.history.updateProgress(for: rig.anime, episode: rig.episodes[1], position: 60, duration: 150)
        rig.history.updateProgress(for: rig.anime, episode: rig.episodes[2], position: 148, duration: 150)
        let model = rig.play()
        defer { model.teardown() }
        try await rig.begun()
        model.togglePlay() // paused, the controls stay

        for size in Snapshots.sizes() + [Snapshots.Size(name: "phone", size: CGSize(width: 402, height: 874)),
                                         Snapshots.Size(name: "phone-landscape", size: CGSize(width: 874, height: 402))] {
            func shoot(_ name: String, settle: Duration = .milliseconds(700)) async {
                await Snapshots.render(PlayerArrangement(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark),
                                       size: size, name: "player-\(name)", style: .dark, settle: settle)
            }
            model.seek(to: 70)
            _ = await waitUntil(timeout: .seconds(4)) { !model.isBuffering && abs(model.player.currentTime().seconds - 70) < 1 }
            model.showControls(autoHide: false)
            await shoot("controls")
            model.beginScrub()
            model.scrub(to: 32)
            _ = await waitUntil(timeout: .seconds(5)) { model.preview.isReady }
            await shoot("scrubbing")
            model.scrub(to: 70)
            model.endScrub()
            model.seek(to: 25)
            await shoot("skip")
            model.seek(to: 130)
            await shoot("upnext-controls")
            // (each picture's a new screen, which shows the controls: hidden once it's up)
            func afterShown(_ change: @escaping () -> Void) {
                Task { try? await Task.sleep(for: .milliseconds(250)); change() }
            }
            afterShown { model.toggleControls() }
            await shoot("upnext", settle: .seconds(1))
            afterShown { model.lock() }
            await shoot("locked", settle: .seconds(1))
            model.unlock()
            // the panel beside or below the video, when partly folded: half the screen
            let half = size.size.width > size.size.height ? CGSize(width: size.size.width / 2, height: size.size.height)
                                                          : CGSize(width: size.size.width, height: size.size.height / 2)
            model.seek(to: 70)
            await Snapshots.render(PlayerControlsView(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark),
                                   size: Snapshots.Size(name: size.name, size: half), name: "player-panel", style: .dark, settle: .milliseconds(700))
            afterShown { model.openEpisodes() }
            await shoot("episodes", settle: .seconds(1.2))
            model.closeEpisodes()
        }
        #expect(Snapshots.written > 0)
    }

    /// It didn't play: the card that says so, for a plain failure and for a missing dub.
    @Test func failures() async throws {
        for (name, error) in [("failed", ProviderError.network("The stream didn’t start. Try another source.")), ("nodub", .noSources(.dub))] {
            let rig = try await PlayerScenarioTests.Rig { _, _, _ in throw error }
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(10)) { model.isFailed })
            for size in [Snapshots.sizes()[0], Snapshots.Size(name: "phone-landscape", size: CGSize(width: 874, height: 402))] {
                await Snapshots.render(PlayerArrangement(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark),
                                       size: size, name: "player-\(name)", style: .dark, settle: .milliseconds(700))
            }
        }
    }
}
