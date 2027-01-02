import AVFoundation
import Foundation
import Testing
import SwiftUI
import UIKit
@testable import SciRoo

/// The player through everything that happens to an episode: skipping, resuming, leaving the app
/// and coming back, links that expire, servers that stop answering. Real playback, from a
/// server on the phone that breaks when told to (see `TestStreams`).
@Suite("Player: every situation", .timeLimit(.minutes(5)))
struct PlayerScenarioTests {
    /// A player on a made-up show of five episodes, streams "e1"…"e5" unless told otherwise.
    @MainActor
    final class Rig {
        let server: TestStreams
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "rig-\(UUID().uuidString).json"))
        var anime = Anime(id: "rig-\(UUID().uuidString)", title: "Rig", source: .miruro, malID: 1)
        var episodes = (1...5).map { Episode(id: "\($0)", number: "\($0)", source: .miruro) }
        /// What's handed over for an episode: how many times it's been asked for, and whether afresh.
        var give: (_ episode: String, _ times: Int, _ fresh: Bool) async throws -> StreamInfo
        private(set) var asked: [(episode: String, fresh: Bool)] = []
        private(set) var model: PlayerModel!

        init(start: Int = 0, give: ((String, Int, Bool) async throws -> StreamInfo)? = nil) async throws {
            let server = try await TestStreams.start()
            if ProcessInfo.processInfo.environment["SCIROO_TRACKED"] == "1" {
                _ = await LocalStreamServer.shared.start()
                StreamRoute.addsTrackAnyway = true
            }
            self.server = server
            self.give = give ?? { episode, _, _ in server.info("e\(episode)") }
            startIndex = start
            supplyInUse.stream = { [weak self] episode, _, _, fresh in
                guard let self else { throw CancellationError() } // asked as its test ended
                self.asked.append((episode.number, fresh))
                return try await self.give(episode.number, self.asked.filter { $0.episode == episode.number }.count, fresh)
            }
            supplyInUse.malID = { _ in nil }
            supplyInUse.skips = { _, _ in [] }
        }

        var supplyInUse = PlayerModel.Supply()
        var startIndex: Int

        @discardableResult
        func play() -> PlayerModel {
            model = PlayerModel(request: PlayerRequest(anime: anime, episodes: episodes, startIndex: startIndex, mode: .sub), history: history, supply: supplyInUse)
            // on screen, as in the app: each in a place of its own, as one that's covered doesn't play
            let view = UIHostingController(rootView: VideoSurface(model: model, fill: false))
            Stage.shared.show(view)
            screen = view
            model.start()
            return model
        }

        /// For a failure: what the player was up to.
        var state: String {
            let item = model.player.currentItem
            let ranges = (item?.loadedTimeRanges ?? []).map { "\(Int($0.timeRangeValue.start.seconds))-\(Int($0.timeRangeValue.end.seconds))" }
            return "\(model.phase) e\(model.episode.number) from \(model.stream?.server ?? "-") at \(model.currentTime) (player \(model.player.currentTime().seconds)), "
                + "control \(model.player.timeControlStatus.rawValue) \(model.player.reasonForWaitingToPlay?.rawValue ?? ""), item \(item?.status.rawValue ?? -1), "
                + "loaded \(ranges), asked \(asked.map { $0.episode + ($0.fresh ? "f" : "") }), requests \(server.recent)"
        }

        /// Not moved to another episode, and not loading.
        func isStill(_ episode: String) -> Bool { model.episode.number == episode && model.phase == .playing }

        private var screen: UIViewController?
        isolated deinit { screen.map(Stage.shared.remove) }

        /// The first episode's playing (else there's nothing to test, and why).
        func begun() async throws {
            guard await waitUntil(timeout: .seconds(12), { self.isPlaying("1") }) else {
                let item = model.player.currentItem
                throw LiveFailure("didn't start: \(model.phase), item \(item?.status.rawValue ?? -1) \(item?.error.map { "\($0)" } ?? ""), "
                    + "at \(model.currentTime) (player \(model.player.currentTime().seconds), \(model.player.timeControlStatus.rawValue) \(model.player.reasonForWaitingToPlay?.rawValue ?? "-"), keepUp \(item?.isPlaybackLikelyToKeepUp ?? false), duration \(item?.duration.seconds ?? 0), ranges \(item?.loadedTimeRanges.first.map { "\($0.timeRangeValue.start.seconds)+\($0.timeRangeValue.duration.seconds)" } ?? "none")), asked \(server.asked(for: "e1"))")
            }
        }

        /// Really playing: the player's own clock is past `time` and running (two looks at it, as
        /// the model shows where a jump is going before it's got there).
        func isPlaying(_ episode: String, past time: Double = 0.3) -> Bool {
            let now = model.player.currentTime().seconds
            guard model.episode.number == episode, model.phase == .playing, model.isPlaying, !model.isBuffering,
                  model.player.timeControlStatus == .playing, model.player.currentItem?.status == .readyToPlay, now > time
            else {
                seen = nil
                return false
            }
            guard let seen, seen.asked == time, seen.at <= now, now < seen.at + 5 else {
                seen = (time, now)
                return false
            }
            return now > seen.at + 0.3
        }

        private var seen: (asked: Double, at: Double)?

        /// The saved place in an episode.
        func place(in episode: String) -> Double? { history.progress(for: anime, episode: Episode(id: episode, number: episode))?.position }
    }

    /// One window for every test's picture, side by side.
    @MainActor
    final class Stage {
        static let shared = Stage()
        private let window: UIWindow?
        private var places: [UIViewController?] = Array(repeating: nil, count: 12)

        private init() {
            window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first.map(UIWindow.init(windowScene:))
            window?.rootViewController = UIViewController()
            window?.isHidden = false
        }

        func show(_ screen: UIViewController) {
            guard let host = window?.rootViewController, let root = host.view, let view = screen.view, let place = places.firstIndex(where: { $0 == nil }) else { return }
            places[place] = screen
            host.addChild(screen)
            let size = CGSize(width: root.bounds.width / 3, height: root.bounds.height / 4)
            view.frame = CGRect(x: size.width * CGFloat(place % 3), y: size.height * CGFloat(place / 3), width: size.width, height: size.height)
            root.addSubview(view)
            screen.didMove(toParent: host)
        }

        func remove(_ screen: UIViewController) {
            screen.willMove(toParent: nil)
            screen.view.removeFromSuperview()
            screen.removeFromParent()
            if let place = places.firstIndex(where: { $0 === screen }) { places[place] = nil }
        }
    }
}

// MARK: Skipping between episodes

extension PlayerScenarioTests {
    @Suite("Skipping between episodes", .serialized)
    struct Skipping {
        @Test func theNextEpisodeStartsAtItsStart() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 40)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 40.5) }, "\(rig.state)")
            model.next()
            #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("2") }, "\(rig.state)")
            #expect(model.currentTime < 10, "started at \(model.currentTime)")
            // and the place in the first is the first's
            #expect(abs((rig.place(in: "1") ?? 0) - 40) < 5)
            #expect((rig.place(in: "2") ?? 0) < 10)
        }

        /// Finished and autoplayed: the first is watched, the next isn't, and starts at its start.
        @Test func autoplayStartsTheNextAtItsStart() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: TestStreams.duration - 2)
            #expect(await waitUntil(timeout: .seconds(20)) { rig.isPlaying("2") }, "\(rig.state)")
            #expect(model.currentTime < 10)
            #expect(rig.history.progress(for: rig.anime, episode: rig.episodes[0])?.isFinished == true)
            #expect(rig.history.progress(for: rig.anime, episode: rig.episodes[1])?.isFinished != true)
        }

        /// Back to one you were in the middle of: where you were in that one.
        @Test func goingBackResumesThatEpisode() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 40)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 40.5) }, "\(rig.state)")
            model.next()
            #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("2") }, "\(rig.state)")
            model.previous()
            #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("1", past: 36) }, "\(rig.state)")
            #expect(model.currentTime < 50)
        }

        /// Skipping again before anything has loaded: the last one asked for, at its start.
        @Test func skippingFastLandsOnTheLastOne() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 40)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 40.3) }, "\(rig.state)")
            model.next(); model.next(); model.next()
            #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("4") }, "\(rig.state)")
            #expect(model.currentTime < 10)
            #expect(rig.place(in: "2") == nil && rig.place(in: "3") == nil)
        }

        /// A source switch still on its way when you skip: it was for the last episode.
        @Test func aLateSourceSwitchDoesNotTakeOverTheNextEpisode() async throws {
            let rig = try await Rig()
            let server = rig.server, episodes = rig.episodes
            rig.supplyInUse.copy = { _, episode, anime, _ in
                try? await Task.sleep(for: .seconds(2.5)) // slow, and not listening for being called off
                return (server.info("other-e\(episode.number)"), episodes, anime)
            }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 40)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 40.3) }, "\(rig.state)")
            model.switchSource(to: .animegg)
            model.next()
            #expect(await waitUntil(timeout: .seconds(15)) { rig.isPlaying("2") }, "\(rig.state)")
            try await Task.sleep(for: .seconds(3))
            #expect(model.stream?.server == "e2")
            #expect(model.currentTime < 15)
        }

        /// Autoplay off: it stays at the end, watched, and Play starts it over.
        @Test func withoutAutoplayItStopsAtTheEnd() async throws {
            UserDefaults.standard.set(false, forKey: Prefs.autoplayNext)
            defer { UserDefaults.standard.removeObject(forKey: Prefs.autoplayNext) }
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: TestStreams.duration - 2)
            #expect(await waitUntil(timeout: .seconds(10)) { !model.isPlaying && model.currentTime > TestStreams.duration - 1.5 }, "\(rig.state)")
            #expect(model.episode.number == "1" && model.phase == .playing)
            #expect(rig.history.progress(for: rig.anime, episode: rig.episodes[0])?.isFinished == true)
            model.togglePlay()
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1") && model.currentTime < 10 }, "\(rig.state)")
        }

        /// No episode before the first or after the last: nothing happens.
        @Test func theEndsOfTheList() async throws {
            let rig = try await Rig(start: 4)
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("5") }, "\(rig.state)")
            model.next()
            #expect(!model.hasNext && rig.isStill("5"))
            model.play(at: 0)
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1") }, "\(rig.state)")
            model.previous()
            #expect(!model.hasPrevious && rig.isStill("1"))
        }

        /// The one playing chosen again in the list isn't lost.
        @Test func choosingTheSameEpisodeKeepsThePlace() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 50)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 50.3) }, "\(rig.state)")
            model.play(at: 0)
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 46) }, "\(rig.state)")
            #expect(model.currentTime < 60)
        }
    }
}

// MARK: Things that go wrong

extension PlayerScenarioTests {
    @Suite("Things that go wrong", .serialized)
    struct GoingWrong {
        /// The server stops answering in the middle: on to another, from the same place.
        @Test func aStallMidEpisodeMovesOn() async throws {
            let rig = try await Rig()
            let server = rig.server
            let other = try await TestStreams.start() // somewhere else entirely, as another server is
            rig.give = { _, _, _ in server.info("dying", fallbacks: [other.info("healthy")]) }
            server.set(.hangsAfter(segment: 20), for: "dying")
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 60) // past what it'll ever send
            let moved = await waitUntil(timeout: .seconds(20)) { rig.isPlaying("1", past: 56) && model.stream?.server == "healthy" }
            #expect(moved, "\(model.phase) from \(model.stream?.server ?? "-") at \(model.currentTime), buffering \(model.isBuffering)")
            #expect(model.currentTime < 75)
        }

        /// A server that never answers at all isn't waited on for long.
        @Test func aDeadServerIsPassedOver() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, _, _ in server.info("dead", fallbacks: [server.info("healthy")]) }
            server.set(.hangs, for: "dead")
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(18)) { rig.isPlaying("1") }, "\(rig.state)")
            #expect(model.stream?.server == "healthy")
        }

        /// A weak signal: slow, but coming. It's waited for, not given up on.
        @Test func slowIsNotDead() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, _, _ in server.info("weak", fallbacks: [server.info("other")]) }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            server.set(.trickles(9), for: "weak")
            model.seek(to: 100)
            var ranges: [String] = []
            for _ in 0..<11 {
                try await Task.sleep(for: .seconds(1))
                ranges.append((model.player.currentItem?.loadedTimeRanges ?? []).map { "\(Int($0.timeRangeValue.start.seconds))-\(String(format: "%.1f", $0.timeRangeValue.end.seconds))" }.joined(separator: ","))
            }
            server.set(.ok, for: "weak")
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 99) }, "\(rig.state)")
            #expect(model.stream?.server == "weak", "\(ranges)")
        }

        /// The same from the start: it answers, slowly, so it isn't dropped for another as slow.
        @Test func slowToStartIsNotDead() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, _, _ in server.info("weak", fallbacks: [server.info("other")]) }
            server.set(.trickles(11), for: "weak")
            let model = rig.play()
            defer { model.teardown() }
            try await Task.sleep(for: .seconds(10.5))
            #expect(model.stream?.server == "weak", "\(rig.state)")
            server.set(.ok, for: "weak")
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1") }, "\(rig.state)")
            #expect(model.stream?.server == "weak")
        }

        /// Every server refuses: it says so soon, rather than going round them.
        @Test func allRefusingSaysSoSoon() async throws {
            let rig = try await Rig()
            let server = rig.server
            for name in ["a", "b", "c"] { server.set(.refuses(404), for: name) }
            rig.give = { _, _, _ in server.info("a", fallbacks: [server.info("b"), server.info("c")]) }
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(12)) { if case .failed = model.phase { true } else { false } }, "\(rig.state)")
            #expect(rig.asked.count <= 2)
        }
    }
}

// MARK: Leaving the app

extension PlayerScenarioTests {
    @Suite("Leaving the app", .serialized)
    struct Leaving {
        /// Paused, away for a long time, and the links have expired: Play plays, soon, from there.
        @Test func comingBackAfterTheLinksExpired() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, times, _ in server.info(times == 1 ? "old" : "new\(times)") }
            server.set(.hangsAfter(segment: 40), for: "old") // the rest never came
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 50)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 50.3) }, "\(rig.state)")
            model.togglePlay()
            model.appLeft(at: .now - 3600)
            server.set(.hangs, for: "old") // the worst of it: not refused, just never answered
            model.appReturned()
            try await Task.sleep(for: .seconds(1.5))
            #expect(!model.isPlaying) // still paused: only you start it
            model.seek(to: 100) // nothing of it is buffered
            let pressed = ContinuousClock.now
            model.togglePlay()
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 97) }, "\(rig.state)")
            #expect(ContinuousClock.now - pressed < .seconds(5))
            #expect(model.stream?.server != "old")
        }

        /// Links refused outright after a while (HTTP 403), mid-episode: fetched again, same place.
        @Test func refusedLinksAreFetchedAgain() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, times, _ in server.info(times == 1 ? "signed" : "resigned\(times)") }
            server.set(.hangsAfter(segment: 12), for: "signed")
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            server.set(.refuses(403), for: "signed")
            model.seek(to: 100)
            let back = await waitUntil(timeout: .seconds(20)) { rig.isPlaying("1", past: 97) }
            #expect(back, "\(model.phase) at \(model.currentTime) from \(model.stream?.server ?? "-")")
            #expect(model.currentTime < 115)
        }

        /// Everything's down, then it isn't: Retry carries on from the same place.
        @Test func retryKeepsThePlace() async throws {
            let rig = try await Rig()
            let server = rig.server
            var working = true
            rig.give = { _, _, _ in
                guard working else { throw ProviderError.network("The server is down") }
                return server.info("e1")
            }
            server.set(.hangsAfter(segment: 25), for: "e1")
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 45)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 45.3) }, "\(rig.state)")
            working = false
            server.set(.refuses(500), for: "e1")
            model.seek(to: 100)
            #expect(await waitUntil(timeout: .seconds(25)) { if case .failed = model.phase { true } else { false } }, "\(rig.state)")
            working = true
            server.set(.ok, for: "e1")
            model.retry()
            let back = await waitUntil(timeout: .seconds(15)) { rig.isPlaying("1", past: 40) }
            #expect(back, "\(model.phase) at \(model.currentTime)")
        }

        /// Failed while you were away (no signal in a tunnel, say): back in the app, it tries again.
        @Test func failedWhileAwayTriesAgain() async throws {
            let rig = try await Rig()
            let server = rig.server
            var working = false
            rig.give = { _, _, _ in
                guard working else { throw ProviderError.network("No connection") }
                return server.info("e1")
            }
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(10)) { if case .failed = model.phase { true } else { false } }, "\(rig.state)")
            model.appLeft()
            working = true
            model.appReturned()
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1") }, "\(rig.state)")
        }

        /// The network goes and comes back in the middle of loading: it waits, and carries on.
        @Test func theNetworkComingBackCarriesOn() async throws {
            let rig = try await Rig()
            let server = rig.server
            server.set(.hangsAfter(segment: 20), for: "e1")
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.networkChanged(offline: true)
            model.seek(to: 80)
            try await Task.sleep(for: .seconds(9))
            #expect(rig.asked.filter { $0.episode == "1" }.count == 1) // no use asking
            #expect(model.phase == .playing)
            server.set(.ok, for: "e1")
            model.networkChanged(offline: false)
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 77) }, "\(rig.state)")
            #expect(model.currentTime < 95)
        }

        /// Reopened after iOS ended the app: from the history, where you were.
        @Test func reopeningResumes() async throws {
            let rig = try await Rig()
            rig.history.record(rig.anime, episode: rig.episodes[2], mode: .sub)
            rig.history.updateProgress(for: rig.anime, episode: rig.episodes[0], position: 42, duration: TestStreams.duration)
            let model = rig.play()
            defer { model.teardown() }
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 38.5) }, "\(rig.state)")
            #expect(model.currentTime < 50)
        }

        /// Leaving the app saves your place there and then.
        @Test func leavingSavesThePlace() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 33)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 33.4) }, "\(rig.state)")
            model.appLeft()
            #expect(abs((rig.place(in: "1") ?? 0) - model.currentTime) < 1.5)
        }

        /// The server on the phone, closed while the app was away, answers again at the same address.
        @Test func thePhonesOwnServerComesBack() async throws {
            let server = LocalStreamServer.shared
            let port = try #require(await server.start())
            #expect(await server.checkUp()) // nothing wrong with it
            #expect(server.serves(URL(string: "http://127.0.0.1:\(port)/x.m3u8")!))
            server.closeForTesting()
            #expect(await !server.checkUp()) // it was gone: started again
            let again = try #require(server.readyPort)
            #expect(again == port)
            #expect(await server.checkUp())
        }

        /// Away only a moment: nothing's fetched again.
        @Test func aGlanceElsewhereChangesNothing() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.togglePlay()
            model.appLeft(at: .now - 5)
            model.appReturned()
            model.togglePlay()
            #expect(await waitUntil(timeout: .seconds(5)) { rig.isPlaying("1") }, "\(rig.state)")
            #expect(rig.asked.filter { $0.episode == "1" }.count == 1)
        }

        /// Left while it was still loading, and what it was waiting for never came.
        @Test func leftWhileLoading() async throws {
            let rig = try await Rig()
            let server = rig.server
            rig.give = { _, times, _ in
                if times == 1 { try? await Task.sleep(for: .seconds(60)) } // cut off
                return server.info("e1")
            }
            let model = rig.play()
            defer { model.teardown() }
            try await Task.sleep(for: .seconds(0.5))
            model.appLeft(at: .now - 120)
            model.appReturned()
            #expect(await waitUntil(timeout: .seconds(5)) { rig.isPlaying("1") }, "\(rig.state)")
        }
    }
}

// MARK: Changing things while it plays

extension PlayerScenarioTests {
    @Suite("Changing things while it plays", .serialized)
    struct Changing {
        /// Another server, another audio, another source: the same place in the same episode.
        @Test func serverAudioAndSourceKeepThePlace() async throws {
            let rig = try await Rig()
            let server = rig.server, episodes = rig.episodes
            rig.give = { episode, times, _ in server.info("take\(times)-e\(episode)", fallbacks: [server.info("second")]) }
            rig.supplyInUse.copy = { _, episode, anime, _ in (server.info("elsewhere-e\(episode.number)"), episodes, anime) }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 50)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 50.3) }, "\(rig.state)")
            model.switchServer()
            #expect(await waitUntil(timeout: .seconds(10)) { rig.isPlaying("1", past: 46) && model.stream?.server == "second" }, "\(rig.state)")
            #expect(model.currentTime < 60)
            model.switchMode(to: .dub)
            #expect(await waitUntil(timeout: .seconds(10)) { rig.isPlaying("1", past: 45) && model.stream?.server == "take2-e1" }, "\(rig.state)")
            #expect(model.currentTime < 65)
            model.switchSource(to: .hianime)
            #expect(await waitUntil(timeout: .seconds(10)) { rig.isPlaying("1", past: 44) && model.stream?.server == "elsewhere-e1" }, "\(rig.state)")
            #expect(model.currentTime < 70)
        }

        /// A source that doesn't have it: what was playing plays on.
        @Test func aSourceWithoutItChangesNothing() async throws {
            let rig = try await Rig()
            rig.supplyInUse.copy = { _, _, _, _ in throw ProviderError.network("Not there") }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.switchSource(to: .animegg)
            #expect(await waitUntil(timeout: .seconds(5)) { model.toast == ProviderError.network("Not there").localizedDescription }, "\(rig.state)")
            #expect(await waitUntil(timeout: .seconds(4)) { rig.isPlaying("1", past: 0.5) }, "\(rig.state)")
            #expect(model.stream?.server == "e1")
        }

        /// The scrubber, and skipping an opening by its button or by itself.
        @Test func scrubbingAndSkippingAnOpening() async throws {
            let rig = try await Rig()
            rig.supplyInUse.skips = { _, _ in [AniSkip.Interval(kind: .opening, start: 20, end: 60)] }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.beginScrub()
            model.scrub(to: 25)
            #expect(model.displayTime == 25)
            model.endScrub()
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 25.2) && model.activeSkip != nil }, "\(rig.state)")
            model.performSkip()
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 60) && model.activeSkip == nil }, "\(rig.state)")
            #expect(model.currentTime < 70)
            // ten seconds at a time, quickly: they add up
            let from = model.currentTime
            model.skip(by: 10); model.skip(by: 10); model.skip(by: 10)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: from + 29) }, "\(rig.state)")
            #expect(model.currentTime < from + 40)
        }

        /// A phone call: paused while it lasts, then on from there; and not if you'd paused it.
        @Test func aCallInTheMiddle() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.interrupted()
            model.player.pause() // as iOS does
            try await Task.sleep(for: .seconds(1))
            #expect(!model.isPlaying)
            model.interruptionEnded(resumes: true)
            #expect(await waitUntil(timeout: .seconds(5)) { rig.isPlaying("1") }, "\(rig.state)")
            model.togglePlay()
            model.interrupted()
            model.interruptionEnded(resumes: true)
            try await Task.sleep(for: .seconds(1))
            #expect(!model.isPlaying)
        }

        /// iOS's media services restart (every player made before is dead): it plays on.
        @Test func mediaServicesRestarting() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.seek(to: 40)
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 40.3) }, "\(rig.state)")
            let old = model.player
            NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
            #expect(await waitUntil(timeout: .seconds(5)) { model.player !== old }, "\(rig.state)")
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("1", past: 36) }, "\(rig.state)")
            #expect(model.currentTime < 55)
        }

        /// A jump that never says it landed doesn't hold up the clock (or the subtitles).
        @Test func aJumpThatNeverSaysSo() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.forgetToLand(at: model.player.currentTime().seconds)
            #expect(model.jump != nil)
            let from = model.currentTime
            #expect(await waitUntil(timeout: .seconds(5)) { model.jump == nil && model.currentTime > from + 0.5 }, "\(rig.state)")
        }

        /// Asked to skip before it's opened: it opens there.
        @Test func skippingWhileItLoads() async throws {
            let rig = try await Rig()
            rig.server.set(.slow(0.4), for: "e1")
            let model = rig.play()
            defer { model.teardown() }
            model.seek(to: 60)
            #expect(await waitUntil(timeout: .seconds(20)) { rig.isPlaying("1", past: 56) }, "\(rig.state)")
            #expect(model.currentTime < 70)
        }
    }
}

extension PlayerScenarioTests {
    @Suite("How it plays", .serialized)
    struct Extras {
        /// Speed holds through pausing, the next episode and a hold for 2×.
        @Test func speed() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.setSpeed(1.5)
            #expect(await waitUntil(timeout: .seconds(3)) { model.player.rate == 1.5 })
            model.beginFast()
            #expect(model.player.rate == 2 && model.isFast)
            model.endFast()
            #expect(model.player.rate == 1.5)
            model.togglePlay()
            #expect(await waitUntil(timeout: .seconds(3)) { !model.isPlaying })
            model.beginFast() // paused: holding does nothing
            #expect(!model.isFast && model.player.rate == 0)
            model.togglePlay()
            #expect(await waitUntil(timeout: .seconds(3)) { model.player.rate == 1.5 })
            model.next()
            #expect(await waitUntil(timeout: .seconds(12)) { rig.isPlaying("2") && model.player.rate == 1.5 }, "\(rig.state)")
        }

        /// The controls stay up under an open menu, whatever goes on, and hide again after; a menu
        /// that never says it closed doesn't leave the player deaf.
        @Test func menusHoldTheControls() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            model.setControlsOverlaid(true)
            try await rig.begun()
            model.showControls()
            model.menuOpened(true)
            #expect(model.isMenuUp)
            model.seek(to: 40)
            try await Task.sleep(for: .seconds(5))
            #expect(model.controlsVisible && model.isMenuUp)
            model.menuOpened(false)
            #expect(await waitUntil(timeout: .seconds(2)) { !model.isMenuUp })
            #expect(await waitUntil(timeout: .seconds(6)) { !model.controlsVisible })
            model.showControls()
            model.menuOpened(true)
            model.menusClosed()
            #expect(await waitUntil(timeout: .seconds(2)) { !model.isMenuUp })
            #expect(await waitUntil(timeout: .seconds(6)) { !model.controlsVisible })
        }

        /// The episodes take the controls' place while it plays on: nothing brings the controls up
        /// under them, a pick starts from its own beginning, and folding puts the list away.
        @Test func episodesTakeTheControlsPlace() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            model.setControlsOverlaid(true)
            try await rig.begun()
            model.videoFill = true
            model.openEpisodes()
            #expect(model.showsEpisodes && !model.controlsVisible)
            #expect(model.isPlaying)
            #expect(await waitUntil(timeout: .seconds(1)) { model.episodesAreIn && !model.fillsScreen })
            model.showControls()
            #expect(!model.controlsVisible)
            model.closeEpisodes()
            #expect(!model.showsEpisodes && model.fillsScreen)
            #expect(await waitUntil(timeout: .seconds(2)) { model.controlsVisible })
            model.openEpisodes()
            model.seek(to: 60)
            _ = await waitUntil(timeout: .seconds(4)) { abs(model.player.currentTime().seconds - 60) < 2 }
            model.pickEpisode(at: 1)
            #expect(model.index == 1 && !model.controlsVisible) // still under the list, which goes in a moment
            #expect(await waitUntil(timeout: .seconds(1)) { !model.showsEpisodes && !model.episodesAreIn })
            #expect(await waitUntil(timeout: .seconds(10)) { model.index == 1 && model.player.currentTime().seconds > 0.2 && model.player.timeControlStatus == .playing })
            #expect(model.player.currentTime().seconds < 20)
            model.openEpisodes()
            model.setControlsOverlaid(false)
            #expect(!model.showsEpisodes && model.controlsVisible)
            model.openEpisodes() // (the panel has them already)
            #expect(!model.showsEpisodes)
            model.setControlsOverlaid(true)
            // made ready while the controls are up, not kept by another arrangement, and closed before it's in: it never comes
            #expect(!model.hasEpisodeList)
            #expect(await waitUntil(timeout: .seconds(3)) { model.hasEpisodeList })
            #expect(!model.episodesAreIn)
            model.openEpisodes()
            #expect(model.controlsLinger)
            model.closeEpisodes(showingControls: false)
            try await Task.sleep(for: .seconds(0.9))
            #expect(!model.showsEpisodes && !model.episodesAreIn && !model.controlsLinger)
        }

        /// A tall screen: with nothing over the picture, the controls and the episodes stay for as long as
        /// you like; a touch is for just the picture, and turned on its side they're over it again.
        @Test func aTallScreenKeepsItsControls() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            model.setControlsOverlaid(true)
            model.setStanding(StandingLayout.make(screen: CGSize(width: 466, height: 678), bar: EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 84), video: .zero))
            try await rig.begun()
            #expect(model.showsStanding && model.listIsSeen && !model.controlsCoverPicture)
            try await Task.sleep(for: .seconds(5))
            #expect(model.controlsVisible && model.showsStanding && !model.hasEpisodeList)
            model.openEpisodes() // (they're there)
            #expect(!model.showsEpisodes)
            model.videoFill = true
            #expect(!model.fillsScreen)
            model.toggleControls()
            #expect(!model.showsStanding && model.fillsScreen && !model.controlsCoverPicture)
            try await Task.sleep(for: .seconds(1))
            model.toggleControls()
            #expect(model.showsStanding)
            model.lock()
            #expect(!model.showsStanding)
            model.unlock()
            #expect(model.showsStanding)
            model.setStanding(nil)
            #expect(model.controlsCoverPicture)
            #expect(await waitUntil(timeout: .seconds(6)) { !model.controlsVisible })
            // another episode picked under the picture plays from its start, the controls where they were
            model.setStanding(StandingLayout.make(screen: CGSize(width: 669, height: 951), bar: EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24), video: .zero))
            #expect(model.showsStanding)
            model.play(at: 1)
            #expect(await waitUntil(timeout: .seconds(10)) { model.index == 1 && model.player.timeControlStatus == .playing })
            #expect(model.showsStanding)
            // folded and back, whichever of the two is measured first: neither loses the other's
            let half = StandingLayout.make(screen: CGSize(width: 455.5, height: 669), bar: EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24), video: .zero)
            let whole = model.standing
            model.setStanding(half, isHalf: true)
            #expect(model.standing == whole)
            model.setControlsOverlaid(false)
            #expect(model.standing == half && model.showsStanding)
            model.setControlsOverlaid(true)
            #expect(model.standing == whole && model.showsStanding)
        }

        /// Closed: your place is saved and it stops at once; its picture stays for as long as the
        /// player takes to slide away, and no longer.
        @Test func closing() async throws {
            let rig = try await Rig()
            let model = rig.play()
            try await rig.begun()
            model.seek(to: 60)
            _ = await waitUntil(timeout: .seconds(4)) { model.player.currentTime().seconds > 60 }
            model.teardown(keepingPicture: true)
            #expect((rig.history.progress(for: rig.anime, episode: rig.episodes[0])?.position ?? 0) >= 59)
            #expect(model.player.rate == 0 && model.player.currentItem != nil)
            #expect(await waitUntil(timeout: .seconds(2)) { model.player.currentItem == nil })
        }

        /// The card comes over the ending in place of Skip Ending; closed, it stays here.
        @Test func upNextCard() async throws {
            let rig = try await Rig()
            rig.supplyInUse.skips = { _, _ in [AniSkip.Interval(kind: .ending, start: 110, end: TestStreams.duration)] }
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            #expect(model.upNext == nil)
            model.seek(to: 111)
            #expect(await waitUntil(timeout: .seconds(8)) { model.upNext?.number == "2" }, "\(rig.state)")
            #expect(model.activeSkip == nil)
            #expect((25...41).contains(model.upNextCountdown ?? 0))
            model.seek(to: 50)
            #expect(await waitUntil(timeout: .seconds(5)) { model.upNext == nil })
            model.seek(to: 111)
            #expect(await waitUntil(timeout: .seconds(8)) { model.upNext != nil })
            model.dismissUpNext()
            model.seek(to: TestStreams.duration - 2)
            #expect(await waitUntil(timeout: .seconds(10)) { !model.isPlaying }, "\(rig.state)")
            #expect(model.episode.number == "1")
        }

        /// Pauses when its time's up; or at the end of the episode, without the next one.
        @Test func sleepTimer() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            model.setSleep(.minutes(15), minute: .milliseconds(100))
            #expect(await waitUntil(timeout: .seconds(4)) { !model.isPlaying })
            #expect(model.sleep == .off)
            model.togglePlay()
            model.setSleep(.endOfEpisode)
            #expect(model.upNextCountdown == nil)
            model.seek(to: TestStreams.duration - 2)
            #expect(await waitUntil(timeout: .seconds(10)) { !model.isPlaying && model.sleep == .off }, "\(rig.state)")
            #expect(model.episode.number == "1")
        }

        /// Dragging the time line shows the picture there, and the episode stays put until you let go.
        @Test func scrubPreview() async throws {
            let rig = try await Rig()
            let model = rig.play()
            defer { model.teardown() }
            try await rig.begun()
            let picture = UIHostingController(rootView: PreviewSurface(player: model.preview.player))
            Stage.shared.show(picture) // over the time line, as you drag
            defer { Stage.shared.remove(picture) }
            model.beginScrub()
            for time in stride(from: 10.0, through: 90, by: 10) { model.scrub(to: time) }
            #expect(await waitUntil(timeout: .seconds(8)) {
                model.preview.isReady && abs(model.preview.player.currentTime().seconds - 90) < 4
            }, "\(model.preview.player.currentTime().seconds), item \(model.preview.player.currentItem?.status.rawValue ?? -9) \(String(describing: model.preview.player.currentItem?.error)), ready \(model.preview.isReady)")
            #expect(model.player.currentTime().seconds < 20)
            #expect(model.preview.player.rate == 0 && model.preview.player.isMuted)
            model.endScrub()
            #expect(await waitUntil(timeout: .seconds(8)) { rig.isPlaying("1", past: 89) }, "\(rig.state)")
            model.next()
            #expect(!model.preview.isReady) // the last episode's picture isn't the next one's
        }
    }
}
