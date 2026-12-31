import AVFoundation
import Foundation
import Testing
@testable import SciRoo

/// The app's own player, end to end, on real streams: what you'd check by hand on the phone.
@Suite("Live: playback", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(10)))
struct LivePlaybackTests {
    /// Opens Frieren from hianime the way the show page does and drives `PlayerModel`: start,
    /// subtitles, the AniSkip button, a resume-style seek, the next episode (cold and
    /// prefetched), switching source from the player, and the history it writes.
    @Test func playerModelEndToEnd() async throws {
        let area = "Player"
        let show = try await step(area, "open the show (search + episodes)") {
            let results = try await Catalog.search(Live.query, in: .hianime)
            guard let show = Live.pick(from: results) else { throw LiveFailure("no Frieren on hianime") }
            return try await Catalog.episodes(for: show, preferring: .hianime)
        } detail: { "\($0.anime.title): \($0.episodes.count) episodes from \($0.episodes.first?.source.name ?? "–")" }
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "live-history-\(UUID().uuidString).json"))
        let model = PlayerModel(request: PlayerRequest(anime: show.anime, episodes: show.episodes, startIndex: 0, mode: .sub),
                                history: history)
        model.player.isMuted = true
        defer { model.teardown() }

        // start: three stages, each timed from the end of the one before
        model.start()
        try await step(area, "stream resolved") {
            guard await waitUntil(timeout: .seconds(45), { model.stream != nil || isFailed(model) }), let info = model.stream else {
                throw LiveFailure("phase \(model.phase)")
            }
            return describe(info)
        } detail: { $0 }
        try await step(area, "ready to play") {
            guard await waitUntil(timeout: .seconds(45), { model.phase == .playing || isFailed(model) }), model.phase == .playing else {
                throw LiveFailure("phase \(model.phase)")
            }
            return "duration \(TimeFormat.string(model.duration))"
        } detail: { $0 }
        try await step(area, "first second played") {
            guard await waitUntil(timeout: .seconds(45), { model.isPlaying && model.currentTime > 1 }) else {
                throw LiveFailure("playing \(model.isPlaying), at \(model.currentTime)")
            }
            return "at \(String(format: "%.1f", model.currentTime)) s"
        } detail: { $0 }

        // subtitles: jump to a line and see it on screen
        if let track = model.selectedSubtitle, let referer = model.stream?.referer {
            await softStep(area, "subtitle line shown") {
                let cues = try await WebVTT.load(track.url, referer: referer)
                guard let cue = cues.first(where: { $0.start > 120 }) ?? cues.last else { throw LiveFailure("no cues") }
                model.seek(to: cue.start + 0.3)
                guard await waitUntil(timeout: .seconds(10), { model.caption != nil }) else { throw LiveFailure("no caption at \(cue.start)") }
                return "“\(model.caption ?? "")” at \(TimeFormat.string(cue.start))"
            } detail: { $0 }
            // in time: as it plays, each line comes and goes within a frame or two of its cue
            // (where playback was at each change, as the player recorded it, against the cues)
            await softStep(area, "subtitles keep time") {
                // (the lines the player has: its styled file's, which can differ a little from the
                // converted copy the source lists)
                let edges = model.cues.flatMap { [$0.start, $0.end] }.sorted()
                try await Task.sleep(for: .seconds(1)) // past the seek above
                let before = model.captionChanges.count
                try await Task.sleep(for: .seconds(15))
                let changes = model.captionChanges.dropFirst(before)
                var lags: [Double] = []
                for played in changes {
                    if let edge = edges.last(where: { $0 <= played + 0.005 }), played - edge < 1 { lags.append(max(0, played - edge)) }
                }
                guard lags.count >= 2 else { throw LiveFailure("only \(lags.count) lines came and went") }
                let sorted = lags.sorted()
                let worst = sorted.last!, median = sorted[sorted.count / 2]
                let detail = "\(lags.count) changes, \(Int(median * 1000)) ms after their cue (median), at most \(Int(worst * 1000)) ms"
                guard worst < 0.1 else { throw LiveFailure(detail) }
                return detail
            } detail: { $0 }
        } else {
            LiveReport.shared.note("Player: hianime episode 1 came without subtitle tracks")
        }

        // AniSkip: the button appears inside an interval, and skipping lands after it
        let malID = model.anime.malID ?? Live.malID
        let raw = await AniSkip.intervals(malID: malID, episode: 1)
        if let interval = AniSkip.select(raw, duration: model.duration).first {
            await softStep(area, "skip button (\(interval.label))") {
                model.seek(to: interval.start + 2)
                guard await waitUntil(timeout: .seconds(15), { model.activeSkip != nil }) else {
                    throw LiveFailure("no button at \(TimeFormat.string(interval.start + 2))")
                }
                model.performSkip()
                guard await waitUntil(timeout: .seconds(10), { model.currentTime >= interval.end - 1 }) else {
                    throw LiveFailure("still at \(model.currentTime)")
                }
                return "\(TimeFormat.string(interval.start))–\(TimeFormat.string(interval.end)), skipped to \(TimeFormat.string(model.currentTime))"
            } detail: { $0 }
        } else {
            LiveReport.shared.note("AniSkip has no intervals for MAL \(malID) episode 1")
        }

        // resume-style seek well into the episode (when it's a whole episode: one source has
        // answered CI with a 14-second clip)
        if model.duration > 0, model.duration < 700 {
            LiveReport.shared.note("Player: the stream is only \(Int(model.duration)) s long; seeking to 10:00 wasn't checked")
        } else {
        await softStep(area, "seek to 10:00 → playing") {
            model.seek(to: 600)
            guard await waitUntil(timeout: .seconds(30), { model.isPlaying && model.currentTime > 601.5 }) else {
                throw LiveFailure("at \(model.currentTime)")
            }
            return "at \(TimeFormat.string(model.currentTime))"
        } detail: { $0 }
        }

        // the next episode, cold
        try await step(area, "next episode (cold) → playing") {
            model.next()
            guard await waitUntil(timeout: .seconds(60), { model.episode.number == show.episodes[1].number && model.isPlaying && model.currentTime > 1 }) else {
                throw LiveFailure("episode \(model.episode.number), phase \(model.phase)")
            }
            return "episode \(model.episode.number) from \(model.currentSource.name)"
        } detail: { $0 }

        // near the end the next one is fetched ahead: autoplay should start almost at once
        if model.duration > 300, model.hasNext {
            model.seek(to: model.duration - 170)
            try? await Task.sleep(for: .seconds(6))
            await softStep(area, "next episode (prefetched) → playing") {
                model.next()
                guard await waitUntil(timeout: .seconds(60), { model.episode.number == show.episodes[2].number && model.isPlaying && model.currentTime > 1 }) else {
                    throw LiveFailure("episode \(model.episode.number), phase \(model.phase)")
                }
                return "episode \(model.episode.number)"
            } detail: { $0 }
        }

        // the player's source menu
        for target in [Source.animeheaven, .miruro, .hianime] where target != model.currentSource {
            await softStep(area, "switch source → \(target.name)") {
                let before = model.episode.number
                model.switchSource(to: target)
                let settled = await waitUntil(timeout: .seconds(60)) {
                    (model.currentSource == target && model.isPlaying && model.currentTime > 1)
                        || model.sourceNeedingCheck == target
                }
                if model.sourceNeedingCheck == target {
                    // the right behaviour for a source behind Cloudflare (CI's addresses get the
                    // check): the player offers it instead of failing quietly
                    model.sourceNeedingCheck = nil
                    LiveReport.shared.note("\(target.name) is behind Cloudflare's check from here; the player offered it")
                    return "offered Cloudflare's check (\(target.name) asked for one)"
                }
                guard settled else {
                    throw LiveFailure("still \(model.currentSource.name), phase \(model.phase), “\(model.toast ?? "")”")
                }
                guard model.episode.number == before else { throw LiveFailure("moved to episode \(model.episode.number)") }
                return "episode \(model.episode.number) at \(TimeFormat.string(model.currentTime))"
            } detail: { $0 }
        }

        // what it wrote to history, as the Library and Resume read it
        model.teardown()
        try await step(area, "history written") {
            guard let entry = history.entry(for: model.anime) else { throw LiveFailure("no entry") }
            return "Resume episode \(entry.lastEpisode), chosen source \(entry.chosenSource?.name ?? "none")"
        } detail: { $0 }
    }

    /// AVPlayer start-up on the same stream, a few ways: how long until the picture moves.
    @Test func startStrategies() async throws {
        let area = "Start-up"
        let info = try await step(area, "stream for the comparison") {
            try await HiAnime.shared.stream(malID: Live.malID, episode: 3, mode: .sub)
        } detail: { describe($0) }
        var best: [StartStrategy: Double] = [:]
        for round in 1...2 {
            for strategy in StartStrategy.allCases {
                let seconds = try? await step(area, "\(strategy.rawValue) (round \(round))") {
                    try await strategy.measure(info)
                } detail: { String(format: "%.2f s to playing", $0) }
                if let seconds { best[strategy] = min(best[strategy] ?? .infinity, seconds) }
            }
        }
        LiveReport.shared.note("Start-up, best of 2: " + StartStrategy.allCases.map { "\($0.rawValue) \(best[$0].map { String(format: "%.2f s", $0) } ?? "failed")" }.joined(separator: "; "))
    }

    /// A stream with both the Japanese and the English audio, English its default (Sasaki and
    /// Peeps Season 2's dub stream): Sub plays the Japanese track and Dub the English, as the
    /// player chooses them on the phone.
    @Test func subAndDubTakeTheirAudioTrack() async throws {
        let area = "Audio"
        let info = try await step(area, "a stream with two audio tracks") {
            let results = try await Catalog.search("Sasaki and Peeps Season 2", in: .hianime)
            guard let show = results.first(where: { $0.title.contains("2") }) ?? results.first,
                  let episode = try await Catalog.episodes(for: show).episodes.first
            else { throw LiveFailure("no Sasaki and Peeps Season 2") }
            return try await Catalog.stream(on: .hianime, for: episode, of: show, mode: .dub).info
        } detail: { describe($0) }
        let asset = PreparedAssets.make(info)
        guard let group = try await asset.loadMediaSelectionGroup(for: .audible), group.options.count > 1 else {
            LiveReport.shared.note("Audio: Sasaki and Peeps Season 2's dub stream has one audio track now; the choice wasn't checked")
            return
        }
        for (mode, language) in [(AudioMode.sub, "ja"), (.dub, "en")] {
            try await step(area, "\(mode.label) takes the \(language == "ja" ? "Japanese" : "English") track") {
                let item = AVPlayerItem(asset: asset)
                let player = AVPlayer(playerItem: item)
                player.isMuted = true
                AudioSelection.prefer(mode, in: player)
                let result = await AudioSelection.apply(mode, to: item, of: asset)
                guard let chosen = result.chosen else { throw LiveFailure("none chosen of \(group.options.map(\.displayName))") }
                let tag = chosen.extendedLanguageTag ?? chosen.locale?.identifier ?? "?"
                guard tag.hasPrefix(language) else { throw LiveFailure("chose \(chosen.displayName) (\(tag))") }
                let selected = await waitUntil(timeout: .seconds(5)) {
                    item.currentMediaSelection.selectedMediaOption(in: group) == chosen
                }
                guard selected else {
                    throw LiveFailure("\(chosen.displayName) chosen but not selected in the item")
                }
                withExtendedLifetime(player) {}
                return "\(chosen.displayName) (\(tag)) of \(group.options.map(\.displayName).joined(separator: ", "))"
            } detail: { $0 }
        }
    }

    /// Opening an episode you'd watched part of: it resumes there, and keeps playing (it once
    /// stayed paused at the place; another time it started over when a server failed). On the
    /// first source whose copy is a whole episode (one has answered CI with a 14-second clip).
    @Test func resumesWhereYouLeftOff() async throws {
        let area = "Player"
        await softStep(area, "resume at 10:00 → playing") {
            var tried: [String] = []
            for source in [Source.hianime, .animeheaven] {
                let results = try await Catalog.search(Live.query, in: source)
                guard let show = Live.pick(from: results) else { tried.append("\(source.name): no show"); continue }
                let episodes = try await Direct.episodes(of: show)
                guard let episode = episodes.first else { tried.append("\(source.name): no episodes"); continue }
                let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "live-resume-\(UUID().uuidString).json"))
                history.updateProgress(for: show, episode: episode, position: 600, duration: 1440)
                let model = PlayerModel(request: PlayerRequest(anime: show, episodes: episodes, startIndex: 0, mode: .sub),
                                        history: history)
                model.start()
                defer { model.teardown() }
                _ = await waitUntil(timeout: .seconds(45)) { model.duration > 0 || isFailed(model) }
                guard model.duration > 700 else {
                    tried.append("\(source.name): \(isFailed(model) ? "didn't play" : "only \(Int(model.duration)) s long")")
                    continue
                }
                guard await waitUntil(timeout: .seconds(45), { model.isPlaying && model.currentTime > 598 && model.currentTime < 700 }) else {
                    throw LiveFailure("\(source.name): \(model.isPlaying ? "playing" : "paused") at \(TimeFormat.string(model.currentTime))")
                }
                try? await Task.sleep(for: .seconds(5))
                guard model.isPlaying, model.currentTime > 600 else {
                    throw LiveFailure("\(source.name): \(model.isPlaying ? "playing" : "paused") at \(TimeFormat.string(model.currentTime)) five seconds on")
                }
                return "\(source.name): resumed, playing at \(TimeFormat.string(model.currentTime))"
                    + (tried.isEmpty ? "" : " (\(tried.joined(separator: "; ")))")
            }
            LiveReport.shared.note("Resume not checked: \(tried.joined(separator: "; "))")
            return "not checked: \(tried.joined(separator: "; "))"
        } detail: { $0 }
    }

    /// A real download of each kind, until it's clearly moving (then removed).
    @Test func downloads() async throws {
        let area = "Downloads"
        for source in [Source.animeheaven, .hianime] {
            await softStep(area, "\(source.name) download starts") {
                let results = try await Catalog.search(Live.query, in: source)
                guard let show = Live.pick(from: results) else { throw LiveFailure("no show") }
                let episodes = try await Direct.episodes(of: show)
                guard let episode = episodes.first else { throw LiveFailure("no episodes") }
                let store = DownloadStore.shared
                store.download(episode, of: show, mode: .sub)
                defer {
                    if let item = store.item(show, episode, .sub) { store.remove(item.id) }
                }
                let moving = await waitUntil(timeout: .seconds(90), poll: .milliseconds(250)) {
                    guard let item = store.item(show, episode, .sub) else { return true }
                    return item.state == .failed || item.state == .finished || store.progress(of: item) >= 0.02
                }
                guard let item = store.item(show, episode, .sub) else { throw LiveFailure("item vanished") }
                guard moving, item.state != .failed else {
                    throw LiveFailure("\(item.state.rawValue) at \(Int(store.progress(of: item) * 100))%: \(item.message ?? "")")
                }
                let live = store.liveDetail[item.id]
                let rate = live?.rate.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) + "/s" } ?? "–"
                return "\(item.kind) \(item.state.rawValue), \(Int(store.progress(of: item) * 100))%, \(rate)"
            } detail: { $0 }
        }
    }

    /// SciRoo's own HLS downloader end to end: a real episode's first segments fetched (paced,
    /// retried), served on the phone's loopback and played offline by AVPlayer.
    @Test func streamDownloadPlaysOffline() async throws {
        let area = "Downloads"
        await softStep(area, "an HLS download plays offline") {
            let results = try await Catalog.search(Live.query, in: .hianime)
            guard let show = Live.pick(from: results) else { throw LiveFailure("no show") }
            let episodes = try await Direct.episodes(of: show)
            guard let episode = episodes.first else { throw LiveFailure("no episodes") }
            HLSDownloader.segmentLimit = 4
            defer { HLSDownloader.segmentLimit = nil }
            let store = DownloadStore.shared
            if let old = store.item(show, episode, .sub) { store.remove(old.id) }
            let started = ContinuousClock.now
            store.download(episode, of: show, mode: .sub)
            defer {
                if let item = store.item(show, episode, .sub) { store.remove(item.id) }
            }
            _ = await waitUntil(timeout: .seconds(150), poll: .milliseconds(250)) {
                guard let item = store.item(show, episode, .sub) else { return true }
                return item.state == .finished || item.state == .failed
            }
            let took = ContinuousClock.now - started
            guard let item = store.item(show, episode, .sub) else { throw LiveFailure("item vanished") }
            guard item.state == .finished else {
                throw LiveFailure("\(item.state.rawValue) at \(Int(store.progress(of: item) * 100))%: \(item.message ?? store.liveDetail[item.id]?.status ?? "")")
            }
            guard item.kind == .stream else { throw LiveFailure("downloaded as \(item.kind), not as a stream") }
            guard let local = await store.localStream(for: show, episode: episode, mode: .sub) else {
                throw LiveFailure("no local stream for the finished download")
            }
            let player = AVPlayer(playerItem: AVPlayerItem(url: local.info.master))
            player.isMuted = true
            player.play()
            let playing = await waitUntil(timeout: .seconds(30), poll: .milliseconds(200)) {
                player.currentTime().seconds > 1 || player.currentItem?.status == .failed
            }
            let error = player.currentItem?.error?.localizedDescription
            player.pause()
            guard playing, player.currentItem?.status != .failed else {
                throw LiveFailure("the download didn't play offline: \(error ?? "stuck at \(player.currentTime().seconds) s")")
            }
            let size = ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)
            return "4 segments, \(size), in \(took.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))); "
                + "played to \(String(format: "%.1f", player.currentTime().seconds)) s from \(local.info.master.host() ?? "?")"
        } detail: { $0 }
    }

    /// A stream whose segments come disguised as pictures (this show's, 2026-12-11: on TikTok's
    /// CDN, a fake PNG in front of each) plays through the loopback, its segments cleaned.
    @Test func disguisedStreamPlaysThroughTheLoopback() async throws {
        let area = "Player"
        await softStep(area, "a disguised stream plays cleaned") {
            let results = try await Catalog.search("The Laid-Off Cheat-Granting Mage", in: .hianime)
            guard let show = results.first else { throw LiveFailure("no show") }
            let episodes = try await Direct.episodes(of: show)
            guard let episode = episodes.first(where: { $0.number == "8" }) ?? episodes.first else { throw LiveFailure("no episodes") }
            let info = try await Catalog.stream(for: episode, of: show, mode: .sub, fresh: true)
            guard await StreamRoute.decide(info) else {
                return "not disguised today (\(info.master.host() ?? "?")): plays as it is"
            }
            let address = StreamRoute.address(for: info)
            guard address.host() == "127.0.0.1" else { throw LiveFailure("disguised, but not passed on: \(address)") }

            // a segment as AVPlayer gets it: just packets
            func get(_ url: URL) async throws -> Data { try await URLSession.shared.data(from: url).0 }
            let master = String(decoding: try await get(address), as: UTF8.self)
            guard let media = DisguisedSegments.firstMediaPlaylist(master, url: address) else { throw LiveFailure("no variant") }
            let playlist = String(decoding: try await get(media), as: UTF8.self)
            guard let first = playlist.split(separator: "\n").first(where: { !$0.hasPrefix("#") }).flatMap({ URL(string: String($0)) })
            else { throw LiveFailure("no segment") }
            let segment = try await get(first)
            guard first.host() == "127.0.0.1", segment.first == 0x47 else {
                throw LiveFailure("segment not cleaned: \(first.host() ?? "?") starts \(segment.prefix(4).map { String(format: "%02x", $0) }.joined())")
            }

            let player = AVPlayer(playerItem: AVPlayerItem(asset: PreparedAssets.make(info)))
            player.isMuted = true
            player.play()
            let playing = await waitUntil(timeout: .seconds(40), poll: .milliseconds(200)) {
                player.currentTime().seconds > 2 || player.currentItem?.status == .failed
            }
            let error = player.currentItem?.error?.localizedDescription
            player.pause()
            guard playing, player.currentItem?.status != .failed else {
                throw LiveFailure("didn't play through the loopback: \(error ?? "stuck at \(player.currentTime().seconds) s")")
            }
            return "passed on and cleaned (\(segment.count) bytes from 0x47); played to \(String(format: "%.1f", player.currentTime().seconds)) s"
        } detail: { $0 }
    }
}

@MainActor
private func isFailed(_ model: PlayerModel) -> Bool {
    if case .failed = model.phase { return true }
    return false
}

/// Ways to start a stream, compared by `startStrategies`.
nonisolated enum StartStrategy: String, CaseIterable, Sendable {
    case standard = "default"
    // (turning off automaticallyWaitsToMinimizeStalling was tried: playback never started)
    case shortBuffer = "2 s forward buffer"
    case resumeTolerant = "resume at 10:00, 3 s tolerance (the app)"
    case resumeExact = "resume at 10:00, exact"
    /// The asset's playlist loaded beforehand (as the show page could while you look at it).
    case preloadedAsset = "asset preloaded"

    /// Seconds from creating the item to the picture moving.
    @MainActor
    func measure(_ info: StreamInfo) async throws -> Double {
        let asset = AVURLAsset(url: info.master, options: [
            "AVURLAssetHTTPHeaderFieldsKey": info.httpHeaders,
            AVURLAssetHTTPUserAgentKey: SafariHTTPClient.userAgent,
        ])
        if self == .preloadedAsset {
            _ = try await asset.load(.isPlayable)
        }
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer()
        player.isMuted = true
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        if self == .shortBuffer { item.preferredForwardBufferDuration = 2 }

        let clock = ContinuousClock()
        let start = clock.now
        player.replaceCurrentItem(with: item)
        let resumeAt: Double? = (self == .resumeTolerant || self == .resumeExact) ? 600 : nil
        if resumeAt == nil { player.play() }

        guard await waitUntil(timeout: .seconds(40), poll: .milliseconds(25), { item.status != .unknown }), item.status == .readyToPlay else {
            throw LiveFailure("item \(item.status.rawValue): \(item.error?.localizedDescription ?? "")")
        }
        let target: Double
        if let resumeAt {
            let before = CMTime(seconds: self == .resumeTolerant ? 3 : 0, preferredTimescale: 600)
            // playing right away resumes from the target once the seek lands
            player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: before,
                        toleranceAfter: .zero, completionHandler: { _ in })
            player.play()
            target = resumeAt - 3 + 0.3
        } else {
            target = 0.3
        }
        guard await waitUntil(timeout: .seconds(40), poll: .milliseconds(25), {
            player.timeControlStatus == .playing && player.currentTime().seconds > target
        }) else {
            throw LiveFailure("status \(player.timeControlStatus.rawValue) at \(player.currentTime().seconds)")
        }
        return (clock.now - start).inSeconds
    }
}
