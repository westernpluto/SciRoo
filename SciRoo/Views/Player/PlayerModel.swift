import AVFoundation
import AVKit
import Combine
import MediaPlayer
import Network
import Observation
#if os(macOS)
import AppKit
#endif

/// Owns the AVPlayer for one player screen: resolves streams, tracks progress for history,
/// renders subtitles, offers AniSkip intervals and publishes Now Playing info.
@Observable
final class PlayerModel {
    enum Phase: Equatable {
        case idle, loading, playing, failed(ProviderError)
    }

    /// (Made again if iOS's media services restart: the old one never plays after that.)
    private(set) var player = AVPlayer()

    private(set) var request: PlayerRequest
    private(set) var index: Int
    private(set) var mode: AudioMode
    private(set) var phase: Phase = .idle
    private(set) var stream: StreamInfo?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    /// The subtitle lines on screen now (several at once: dialogue and a sign).
    private(set) var activeCues: [WebVTT.Cue] = []
    /// Where playback is on the subtitles' clock, kept only while a line on screen fades or
    /// moves (so nothing else redraws thirty times a second).
    private(set) var subtitleClock: Double = 0
    /// The ASS renderer, for an ASS file: it draws everything the file says (see `ASSRenderer`). Nil
    /// for WebVTT and SRT, which the app's own overlay draws.
    private(set) var assRenderer: ASSRenderer?
    @ObservationIgnored private var assTask: Task<Void, Never>?
    /// An ASS file is being read for the renderer: nothing's drawn until it's in (not its lines
    /// in the overlay's simpler look for a moment, then as written).
    private(set) var isPreparingASS = false
    /// Their text (for accessibility and the tests).
    var caption: String? { activeCues.isEmpty ? nil : activeCues.map(\.text).joined(separator: "\n") }
    /// Where playback was (its own clock, less the subtitle timing) each time the lines on
    /// screen changed, the last few: how the tests see that lines keep time.
    @ObservationIgnored private(set) var captionChanges: [Double] = []
    /// The video's own size, to place subtitles on the picture.
    private(set) var videoSize: CGSize = .zero
    private(set) var selectedSubtitle: SubtitleTrack?
    private(set) var activeSkip: AniSkip.Interval?
    private(set) var quality: Int
    private(set) var subtitlesEnabled: Bool
    private(set) var toast: String?
    private(set) var controlsVisible = true { didSet { if !controlsVisible { hiddenTime = currentTime } } }
    /// False when an overlay arrangement has split the controls away from the video (folded iPhone Duo).
    private(set) var controlsOverlaid = true
    var isScrubbing = false
    var scrubTime: Double = 0
    var videoFill = false
    /// The episodes are up, and the picture has moved over for them (see `EpisodesLayout`).
    private(set) var showsEpisodes = false
    /// The list is there, if out of sight: made ahead of time (`readyEpisodes`), so that opening it
    /// only has to move it. Making it takes several frames, and the slide in began with a stop.
    private(set) var hasEpisodeList = false
    /// It's in, or on its way: a moment after `showsEpisodes` (see `openEpisodes`).
    private(set) var episodesAreIn = false
    /// It's on its way out: what goes on the picture waits for it to be gone.
    private(set) var episodesAreLeaving = false
    /// The controls the list was opened from: out of sight at once, but there until it's in (taking
    /// them apart takes a few frames too).
    private(set) var controlsLinger = false
    /// Where they and the picture go on this screen.
    var episodesLayout: EpisodesLayout?
    /// On a screen that's taller than it's wide, and on the page to the left of iPhone Duo's hinge:
    /// where the picture goes, with everything else under it (see `StandingLayout`).
    var standing: StandingLayout? { controlsOverlaid ? wholeStanding : halfStanding }
    /// On the whole screen, and on the half of a folded one that has the picture: each measured by who's
    /// there, in no particular order, so neither is written over the other.
    private var wholeStanding: StandingLayout?
    private var halfStanding: StandingLayout?
    /// The picture's up there and the rest is under it: until the picture's touched for just the picture.
    var showsStanding: Bool { standing != nil && !isFailed && (!controlsOverlaid || (controlsVisible && !isLocked)) }
    /// There's a list of episodes on the screen.
    var listIsSeen: Bool { episodesAreIn || showsStanding || !controlsOverlaid }
    /// The controls are on the picture itself.
    var controlsCoverPicture: Bool { controlsOverlaid && controlsVisible && !isLocked && standing == nil }
    /// The picture fills the screen (not while it shares it).
    var fillsScreen: Bool { videoFill && !episodesAreIn && !showsStanding }
    var isPictureInPictureActive = false {
        didSet { if isPictureInPictureActive != oldValue { trackSubtitles() } }
    }
    /// A source the player tried to switch to that wants Cloudflare's check first; the screen
    /// shows the check and switches once it's done.
    var sourceNeedingCheck: Source?

    @ObservationIgnored weak var pictureInPicture: AVPictureInPictureController?
    /// The player's showing SciRoo's lines as the stream's track (see `trackSubtitles`): which copy
    /// of it, for which item, with what on it.
    @ObservationIgnored private(set) var showsTrack = false
    @ObservationIgnored private var trackCopy = 0
    @ObservationIgnored private var trackLines: TrackLines?
    @ObservationIgnored private weak var trackItem: AVPlayerItem?
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    private let history: HistoryStore
    @ObservationIgnored private(set) var cues: [WebVTT.Cue] = []
    /// The opening, ending and recap in this video (marked on the scrubber).
    private(set) var skipIntervals: [AniSkip.Interval] = []
    @ObservationIgnored private var rawSkipIntervals: [AniSkip.Interval] = []
    @ObservationIgnored private var skipIntervalsDuration: Double = -1
    @ObservationIgnored private var skippedIntervals: Set<AniSkip.Interval> = []
    @ObservationIgnored private var timeObserver: Any?
    /// Subtitles' own clock (see `start`).
    @ObservationIgnored private var subtitleObserver: Any?
    /// How much later (+) or earlier (−) than their file says subtitles show: this show's, on
    /// this source (see `SubtitleTiming`).
    private(set) var subtitleDelay: Double = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    @ObservationIgnored private var audioTask: Task<Void, Never>?
    /// The episode whose subtitles were looked for on another copy (once an episode).
    @ObservationIgnored private var subtitleRecoveryFor: String?
    /// The stream's own subtitles, shown by the player when no listed track loads.
    private var inStreamSubtitles: (group: AVMediaSelectionGroup, option: AVMediaSelectionOption)?
    /// No subtitles loaded for this stream while they were off: turned on, they're looked for again.
    @ObservationIgnored private var subtitlesUnfound = false
    @ObservationIgnored private var skipTask: Task<Void, Never>?
    @ObservationIgnored private var sourceTask: Task<Void, Never>?
    /// Skip times saved with a download (played offline, so AniSkip isn't asked).
    @ObservationIgnored private var offlineSkips: [AniSkip.Interval]?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var itemObservers: Set<AnyCancellable> = []
    @ObservationIgnored private var playerObservers: Set<AnyCancellable> = []
    @ObservationIgnored private var controlObservers: Set<AnyCancellable> = []
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var lastSavedTime: Double = 0
    /// The saved place this episode resumed at. Nothing earlier is saved over it unless you went
    /// back yourself: a stream that starts over by itself (a server that failed, a seek that
    /// didn't land) mustn't lose your place.
    @ObservationIgnored private var resumedFrom: Double?
    /// Seeks you've made (a resume's retry doesn't override one), and whether you've paused.
    @ObservationIgnored private var seeksByYou = 0
    @ObservationIgnored private var pausedByYou = false
    /// It was playing when a call (or another app's sound) interrupted it.
    @ObservationIgnored private var playingBeforeInterruption = false
    @ObservationIgnored private var resumeCheck: Task<Void, Never>?

    /// Where you are in the episode: where it's about to resume (a seek still waiting for the
    /// stream to start), else where it's playing. What switching server, source or audio keeps.
    private var whereYouAre: Double { pendingSeek ?? jump?.target ?? currentTime }
    /// A jump that hasn't landed: until it does, the player still says where it was before, which
    /// isn't your place any more (a server that stops there would have lost it).
    @ObservationIgnored private(set) var jump: (target: Double, number: Int)?
    @ObservationIgnored private var jumps = 0

    /// A jump doesn't always say it's landed: playing on from there, it has.
    func noticeLanding(at seconds: Double) {
        guard let jump, player.timeControlStatus == .playing, seconds > jump.target - 4, seconds < jump.target + 30 else { return }
        // (just after the jump the clock can already say so, before there's a picture: a little on)
        if seconds > jump.target + 0.5 { self.jump = nil }
    }

    #if DEBUG
    /// For the tests: a jump whose word never comes.
    func forgetToLand(at seconds: Double) {
        jumps += 1
        jump = (seconds, jumps)
    }
    #endif

    /// Every jump goes through here.
    private func jump(to target: Double, before: CMTime, after: CMTime, landed: (@MainActor (Bool) -> Void)? = nil) {
        jumps += 1
        let number = jumps
        jump = (target, number)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: before, toleranceAfter: after) { [weak self] finished in
            Task { @MainActor in
                if let self, self.jump?.number == number { self.jump = nil }
                landed?(finished)
            }
        }
    }
    @ObservationIgnored private var started = false
    /// The next episode's stream was asked for ahead of time (near the end of this one).
    @ObservationIgnored private var prefetchedNext = false
    /// This episode's stream was already fetched afresh after a failure (once per episode).
    @ObservationIgnored private var retriedFresh = false
    /// Counts streams handed to the player, so a late check knows whether it's still current.
    @ObservationIgnored private var generation = 0

    // How it plays (see "Speed", "Sleep timer", "Up next")

    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    /// Kept from one episode to the next, until the player's closed.
    private(set) var speed: Float = 1
    /// Twice as fast while a finger's held on the picture.
    private(set) var isFast = false
    private(set) var sleep: SleepTimer = .off
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    /// The next episode's card is up (over the ending, or the last seconds).
    private(set) var showsUpNext = false
    /// You closed the card: it stays on this episode when it ends.
    @ObservationIgnored private var staysHere = false
    /// How far ahead the video has loaded.
    private(set) var bufferedUntil: Double = 0
    /// Controls locked: touches do nothing until it's unlocked.
    var isLocked = false
    /// Locked, and touched: the way to unlock it shows for a moment.
    private(set) var showsUnlock = false
    @ObservationIgnored private var unlockTask: Task<Void, Never>?
    private(set) var isAirPlaying = false
    /// How much of the screen's bottom the controls take when they're up (the subtitles and the
    /// skip button stay clear of them).
    var coveredBottom: CGFloat = 140
    /// The menus and lists open over the controls: they stay up until they're all closed.
    @ObservationIgnored private var openMenus = 0
    /// One is, or was a moment ago: the touch that closes it does nothing else.
    private(set) var isMenuUp = false
    @ObservationIgnored private var menuTask: Task<Void, Never>?
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    @ObservationIgnored private var leaveTask: Task<Void, Never>?
    /// Nothing of the episode to show yet: its still stands in for it.
    private(set) var awaitsPicture = true
    /// The picture above the scrubber while you drag it.
    let preview = ScrubPreview()
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var artwork: (url: URL, image: MPMediaItemArtwork)?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?

    // Kept playing (see "Staying alive")

    /// When this stream was fetched: its links are signed, and run out.
    @ObservationIgnored private var streamDate = Date.distantPast
    @ObservationIgnored private var leftAt: Date?
    /// The stream fetched afresh as you came back, to play from when you press Play (or when the
    /// old one doesn't answer), and whether you were away so long that it's used in any case.
    @ObservationIgnored private var standby: StreamInfo?
    @ObservationIgnored private var standbyTask: Task<Void, Never>?
    @ObservationIgnored private var prefersStandby = false
    /// What's open can't play any more (iOS closed the phone's own server): opened again on Play.
    @ObservationIgnored private var needsReopening = false
    /// Which run of the phone's own server the stream was opened on.
    @ObservationIgnored private var serverRun = 0
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    /// Waiting for video: since when, where, and how much was there then.
    @ObservationIgnored private var stuck: (since: Date, at: Double, loaded: Double)?
    @ObservationIgnored private var steadySeconds = 0
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    /// No network at all: playback waits for it rather than trying one server after another.
    private(set) var isOffline = false
    @ObservationIgnored private var startWatchdog: Task<Void, Never>?

    var anime: Anime { request.anime }
    var episodes: [Episode] { request.episodes }
    var episode: Episode { episodes[index] }
    var hasNext: Bool { index + 1 < episodes.count }
    var hasPrevious: Bool { index > 0 }
    var isFailed: Bool { if case .failed = phase { true } else { false } }
    var variants: [StreamVariant] { stream?.variants ?? [] }
    var subtitleTracks: [SubtitleTrack] { stream?.subtitles ?? [] }
    /// There are subtitles to turn on or off: listed tracks, or the stream's own.
    var hasSubtitles: Bool { !subtitleTracks.isEmpty || inStreamSubtitles != nil }
    /// The app draws them, so it can show them earlier or later (the stream's own keep its time).
    var canTimeSubtitles: Bool { inStreamSubtitles == nil }
    /// What the time line shows. It stands still once the controls are on their way out: a line that
    /// went on gliding was never done, and was kept, and drawn, for as long as the controls were away.
    var displayTime: Double { isScrubbing ? scrubTime : controlsOverlaid && !controlsVisible ? hiddenTime : currentTime }
    @ObservationIgnored private var hiddenTime = 0.0
    var qualityLabel: String {
        guard quality > 0 else { return "Auto" }
        return variants.first(where: { $0.height <= quality })?.label ?? "\(quality)p"
    }

    private var defaults: UserDefaults { .standard }
    private var autoplayNext: Bool { defaults.object(forKey: Prefs.autoplayNext) as? Bool ?? true }
    private var showSkipButtons: Bool { defaults.object(forKey: Prefs.showSkipButtons) as? Bool ?? true }
    private var autoSkip: Bool { defaults.bool(forKey: Prefs.autoSkipIntros) }

    /// Where streams and skip times come from (the tests have their own).
    struct Supply {
        var stream: (_ episode: Episode, _ anime: Anime, _ mode: AudioMode, _ fresh: Bool) async throws -> StreamInfo = {
            try await Catalog.stream(for: $0, of: $1, mode: $2, fresh: $3)
        }
        /// Another source's copy of an episode (switching source by hand).
        var copy: (_ source: Source, _ episode: Episode, _ anime: Anime, _ mode: AudioMode) async throws
            -> (info: StreamInfo, episodes: [Episode], anime: Anime) = {
            try await Catalog.stream(on: $0, for: $1, of: $2, mode: $3)
        }
        var malID: (Anime) async -> Int? = { await MALLookup.malID(for: $0) }
        var skips: (_ malID: Int, _ episode: Int) async -> [AniSkip.Interval] = { await AniSkip.intervals(malID: $0, episode: $1) }
    }

    @ObservationIgnored private let supply: Supply

    init(request: PlayerRequest, history: HistoryStore, supply: Supply = Supply()) {
        self.supply = supply
        self.request = request
        self.index = request.startIndex
        self.mode = request.mode
        self.history = history
        self.quality = UserDefaults.standard.integer(forKey: Prefs.preferredQuality)
        self.subtitlesEnabled = UserDefaults.standard.object(forKey: Prefs.subtitlesEnabled) as? Bool ?? true
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        attachPlayer()
        #if os(iOS)
        // headphones taken out: iOS paused it, and it stays paused as if you had
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .compactMap { note in
                (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            }
            .filter { $0 == .oldDeviceUnavailable }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pausedByYou = true }
            .store(in: &playerObservers)
        // a call (or another app's sound): paused while it lasts, then on from there if iOS says to
        NotificationCenter.default.publisher(for: AVAudioSession.didBecomeInactiveNotification)
            .filter { ($0.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.interruptionContext != nil }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.interrupted() }
            .store(in: &playerObservers)
        NotificationCenter.default.publisher(for: AVAudioSession.resumptionRecommendationNotification)
            .map { ($0.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext)?.recommendation == .shouldResume }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.interruptionEnded(resumes: $0) }
            .store(in: &playerObservers)

        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.appLeft() }
            .store(in: &playerObservers)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.appReturned() }
            .store(in: &playerObservers)
        NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.mediaServicesRestarted() }
            .store(in: &playerObservers)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.routeChanged() }
            .store(in: &playerObservers)
        #else
        // the lid closed on it, or the Mac told to sleep: as leaving an iPhone's app is
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in self?.appLeft() }
            .store(in: &playerObservers)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.appReturned() }
            .store(in: &playerObservers)
        #endif
        isAirPlaying = StreamRoute.airPlaying
        watchNetwork()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.checkHealth()
            }
        }

        configureRemoteCommands()
        load(resume: true)
    }

    /// The player's clocks and state, watched.
    private func attachPlayer() {
        player.allowsExternalPlayback = true
        player.defaultRate = speed
        #if os(macOS)
        player.volume = volume
        player.isMuted = isMuted
        player.publisher(for: \.isExternalPlaybackActive)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isAway in
                StreamRoute.airPlaying = isAway
                self?.routeChanged()
            }
            .store(in: &controlObservers)
        #endif
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            MainActor.assumeIsolated { self.tick(seconds) }
        }
        // subtitles keep finer time than the controls' clock (four times a second): read from
        // the player thirty times a second, a line comes and goes within a frame or so of its cue
        subtitleObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            MainActor.assumeIsolated { self.tickSubtitles(seconds) }
        }

        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.timeControlStatusChanged(status) }
            .store(in: &controlObservers)
    }

    private func detachPlayer() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let subtitleObserver {
            player.removeTimeObserver(subtitleObserver)
            self.subtitleObserver = nil
        }
        controlObservers.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func interrupted() {
        playingBeforeInterruption = !pausedByYou && phase == .playing
        pausedByYou = true
    }

    func interruptionEnded(resumes: Bool) {
        guard playingBeforeInterruption else { return }
        playingBeforeInterruption = false
        // as if you'd pressed Play: what it played from may have gone during a long call
        if resumes { playNow() }
    }

    /// `keepingPicture`: it stays as it stopped while the player slides off the screen.
    func teardown(keepingPicture: Bool = false) {
        saveProgress()
        for task in [loadTask, subtitleTask, assTask, audioTask, skipTask, hideTask, toastTask, sourceTask, startWatchdog, resumeCheck,
                     standbyTask, healthTask, sleepTask, artworkTask, unlockTask, menuTask, listTask, lingerTask, leaveTask, previewTask, trackTask] {
            task?.cancel()
        }
        preview.close()
        pathMonitor?.cancel()
        pathMonitor = nil
        itemObservers.removeAll()
        playerObservers.removeAll()
        if keepingPicture {
            player.pause()
            Task {
                try? await Task.sleep(for: .seconds(0.7))
                detachPlayer()
            }
        } else {
            detachPlayer()
        }
        let center = MPRemoteCommandCenter.shared()
        let commands: [MPRemoteCommand] = [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                        center.skipForwardCommand, center.skipBackwardCommand, center.nextTrackCommand,
                        center.previousTrackCommand, center.changePlaybackPositionCommand, center.changePlaybackRateCommand]
        for command in commands { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        history.saveNow()
        started = false
    }

    // MARK: Staying alive

    /// Away for longer than this, the stream's links are fetched again on the way back; for longer
    /// than `longAway`, what was open isn't trusted at all.
    private static let away: TimeInterval = 45, longAway: TimeInterval = 300
    /// Links this old are fetched again when the stream stops answering, before trying elsewhere.
    private static let linkAge: TimeInterval = 240

    /// The app's gone to the background: your place is saved now, as iOS may end it there.
    func appLeft(at time: Date = .now) {
        saveProgress()
        history.saveNow()
        leftAt = time
    }

    /// The app's back. While it was away iOS may have closed its connections and the server on
    /// the phone, and the links may have run out: what Play needs is made ready now, so pressing
    /// it plays, instead of waiting on an address that doesn't answer. (Playing on in the
    /// background, Picture in Picture say, it's left alone.)
    func appReturned() {
        guard let left = leftAt else { return }
        leftAt = nil
        let gone = Date.now.timeIntervalSince(left)
        if case .failed(.network) = phase { return load(resume: false, startAt: place, fresh: true, isRecovery: true) }
        if phase == .loading, gone > 10 {
            // left while it was loading: whatever it was waiting for was cut off with the app
            return load(resume: pendingSeek == nil, startAt: pendingSeek, fresh: gone > Self.away, isRecovery: true)
        }
        guard phase == .playing, player.timeControlStatus != .playing else { return }
        prefersStandby = gone > Self.longAway
        if let url = (player.currentItem?.asset as? AVURLAsset)?.url, LocalStreamServer.shared.carries(url) {
            let opened = serverRun
            Task { [weak self] in
                await LocalStreamServer.shared.checkUp()
                guard let self, self.serverRun == opened, LocalStreamServer.shared.run != opened else { return }
                self.needsReopening = true
                // it was playing on (or you've pressed Play already): now
                if self.isPlaying { self.playNow() }
            }
        }
        guard gone > Self.away, stream?.isOffline == false else { return }
        let episode = self.episode, anime = self.anime, mode = self.mode, current = generation
        standbyTask?.cancel()
        standbyTask = Task { [weak self, supply] in
            guard let info = try? await supply.stream(episode, anime, mode, true), !Task.isCancelled else { return }
            await PreparedAssets.prepare(info)
            guard let self, !Task.isCancelled, self.generation == current else { return }
            self.standby = info
            // pressed already, and the old stream's still thinking
            if self.isPlaying, self.isBuffering { self.playNow() }
        }
    }

    /// Plays what's open, or what was made ready in its place.
    private func playNow() {
        if case .failed = phase { return retry() } // from the lock screen, say
        pausedByYou = false
        if let ready = standby, prefersStandby || isBuffering || needsReopening {
            swap(to: ready)
        } else if needsReopening {
            load(resume: false, startAt: place, isRecovery: true)
        } else {
            player.play()
        }
    }

    /// The same episode from another stream, from where it is.
    private func swap(to info: StreamInfo) {
        let position = whereYouAre
        saveProgress()
        itemObservers.removeAll()
        pendingSeek = position > 5 ? position : nil
        phase = .loading
        begin(info, episode: episode, switchingServer: true)
    }

    /// Where to carry on from after opening it again (nil: the start).
    private var place: Double? { whereYouAre > 5 ? whereYouAre : nil }

    /// Once a second: playback that's waiting with nothing coming in is moved on, from where it
    /// is. With something coming in, it's only slow; with no network, it waits for that.
    private func checkHealth() {
        updateBuffered()
        guard phase == .playing, !isScrubbing, let item = player.currentItem,
              player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        else {
            stuck = nil
            steadySeconds = player.timeControlStatus == .playing ? steadySeconds + 1 : 0
            // it's been fine for a while: trouble from here on is new trouble
            if steadySeconds == 30 { retriedFresh = false }
            return
        }
        steadySeconds = 0
        let at = player.currentTime().seconds
        let loaded = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.filter { $0 >= at }.max() ?? at
        guard let before = stuck, abs(before.at - at) < 0.5, loaded < before.loaded + 0.5 else {
            stuck = (.now, at, loaded)
            return
        }
        guard !isOffline || stream?.isOffline == true else {
            stuck = (.now, at, loaded)
            return
        }
        let waited = Date.now.timeIntervalSince(before.since)
        // it has what it needs and still waits: told to get on with it
        if waited >= 1.5, loaded > at + 3 { player.playImmediately(atRate: isFast ? max(2, speed) : speed) }
        // (a TV loads the stream itself, and says little of how it's getting on)
        guard waited >= (player.isExternalPlaybackActive ? 25 : standby == nil ? 6 : 2) else { return }
        stuck = nil
        if standby != nil {
            playNow()
        } else if !recover() {
            phase = .failed(.network("The stream stopped answering"))
        }
    }

    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in self?.networkChanged(offline: offline) }
        }
        monitor.start(queue: DispatchQueue(label: "dev.sciroo.player.network"))
        pathMonitor = monitor
    }

    func networkChanged(offline: Bool) {
        guard offline != isOffline else { return }
        isOffline = offline
        stuck = nil
        guard stream?.isOffline != true else { return }
        if offline {
            if phase == .loading || isBuffering { flash("No connection. Waiting for it…") }
        } else if case .failed(.network) = phase {
            load(resume: false, startAt: place, fresh: true, isRecovery: true)
        } else if phase == .playing, isPlaying, isBuffering {
            // its connections were on the old network
            swapToSameStream()
        } else if phase == .loading, stream != nil {
            watchStartUp()
        }
    }

    private func swapToSameStream() {
        if let stream { swap(to: stream) }
    }

    /// iOS's media services crashed and restarted: players made before never play again.
    private func mediaServicesRestarted() {
        let position = place, wasPlaying = isPlaying
        itemObservers.removeAll()
        detachPlayer()
        player = AVPlayer()
        attachPlayer()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
        if wasPlaying { load(resume: false, startAt: position, isRecovery: true) } else {
            currentTime = position ?? 0
            needsReopening = true
            phase = .playing
        }
    }

    // MARK: Episodes

    func play(at newIndex: Int) {
        guard episodes.indices.contains(newIndex) else { return }
        // your place in the one that's playing, before "this episode" means another: saved after,
        // it was the next one's, which then started there
        saveProgress()
        jump = nil
        sourceTask?.cancel()
        itemObservers.removeAll()
        player.replaceCurrentItem(with: nil)
        index = newIndex
        load(resume: true)
    }

    func next() { play(at: index + 1) }
    func previous() { play(at: index - 1) }
    func retry() { load(resume: place == nil, startAt: place, fresh: true) }

    /// This episode's download, if any (in this audio mode).
    var download: DownloadItem? { DownloadStore.shared.item(anime, episode, mode) }

    func downloadEpisode() {
        DownloadStore.shared.download(episode, of: anime, mode: mode)
        flash("Downloading Episode \(episode.number)")
    }

    /// The source playing now (it can differ from the episode's own after a fallback).
    var currentSource: Source { stream?.source ?? episode.source }

    /// Sources to offer in the player: all of them for sub, those with dubs for dub.
    var sourceChoices: [Source] { Source.allCases.filter { mode == .sub || $0.hasDub } }

    /// Plays this episode from `target` instead, keeping the position; next and previous carry on
    /// there, and the show remembers the choice for resuming. If `target` doesn't have it, says so
    /// and keeps playing what was playing.
    func switchSource(to target: Source) {
        guard target != currentSource else { return }
        let position = whereYouAre, episode = self.episode, mode = self.mode, show = anime
        sourceTask?.cancel()
        flash("Loading from \(target.name)…")
        sourceTask = Task { [weak self, supply] in
            do {
                let result = try await supply.copy(target, episode, show, mode)
                // (you may have moved to another episode while it was on its way)
                guard let self, !Task.isCancelled, self.episode.listID == episode.listID,
                      self.adopt(result, from: target, at: position) else { return }
                self.flash("Playing from \(target.name)")
            } catch is CancellationError {
                // superseded
            } catch ProviderError.cloudflare {
                guard let self, !Task.isCancelled else { return }
                self.flash("\(target.name) wants a quick check")
                self.sourceNeedingCheck = target
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.flash(ProviderError(error).localizedDescription)
            }
        }
    }

    /// Plays another source's copy of this episode from `position`, carrying on with that
    /// source's episode list. False when its list doesn't have this episode.
    @discardableResult
    private func adopt(_ result: (info: StreamInfo, episodes: [Episode], anime: Anime), from target: Source,
                       at position: Double) -> Bool {
        let episode = self.episode
        guard let newIndex = result.episodes.firstIndex(where: { $0.isSameNumber(as: episode) }) else { return false }
        var anime = result.anime
        anime.merge(self.anime)
        request.anime = anime
        request.episodes = result.episodes
        index = newIndex
        saveProgress()
        itemObservers.removeAll()
        player.replaceCurrentItem(with: nil)
        pendingSeek = position > 5 ? position : nil
        phase = .loading
        begin(result.info, episode: result.episodes[newIndex], switchingServer: true)
        history.setChosenSource(target, for: anime)
        return true
    }

    /// Other servers the source offered for this episode (Miruro lists several).
    var canSwitchServer: Bool { !(stream?.fallbacks.isEmpty ?? true) }

    /// Moves to the next server, keeping the position. Returns false when there's none left.
    @discardableResult
    func switchServer() -> Bool {
        guard let current = stream, var next = current.fallbacks.first else { return false }
        next.fallbacks = Array(current.fallbacks.dropFirst())
        // a server that never started had nothing played: the place it was to resume at stays
        let position = whereYouAre
        itemObservers.removeAll()
        player.replaceCurrentItem(with: nil)
        pendingSeek = position > 5 ? position : nil
        phase = .loading
        begin(next, episode: episode, switchingServer: true)
        flash("Switched to \(next.server ?? "another server")")
        return true
    }

    /// Sub ↔ dub keeps the current position: it's the same episode.
    func switchMode(to newMode: AudioMode) {
        guard newMode != mode else { return }
        let position = whereYouAre
        mode = newMode
        load(resume: false, startAt: position > 5 ? position : nil)
    }

    private func load(resume: Bool, startAt: Double? = nil, fresh: Bool = false, isRecovery: Bool = false) {
        if !isRecovery { retriedFresh = false }
        loadTask?.cancel()
        subtitleTask?.cancel()
        skipTask?.cancel()
        saveProgress()
        jump = nil
        standbyTask?.cancel()
        standby = nil
        needsReopening = false
        itemObservers.removeAll()
        // opened again in the same place, its last frame stays up until the new one's there
        if isRecovery { player.pause() } else { player.replaceCurrentItem(with: nil) }

        stream = nil
        cues = []
        activeCues = []
        selectedSubtitle = nil
        inStreamSubtitles = nil
        dropASSRenderer()
        skipIntervals = []
        rawSkipIntervals = []
        skipIntervalsDuration = -1
        skippedIntervals = []
        activeSkip = nil
        showsUpNext = false
        staysHere = false
        isFast = false
        bufferedUntil = 0
        previewTask?.cancel()
        preview.close()
        if !isRecovery {
            currentTime = 0
            duration = 0
            awaitsPicture = true
        }
        lastSavedTime = 0
        prefetchedNext = false
        phase = .loading
        showControls()

        let episode = self.episode
        let mode = self.mode
        let anime = self.anime
        // the place it resumes from holds across a recovery, or a switch of server or audio
        if startAt == nil { resumedFrom = nil }
        if let startAt {
            pendingSeek = startAt
        } else if resume, let saved = history.progress(for: anime, episode: episode), saved.isResumable {
            pendingSeek = saved.position
            resumedFrom = saved.position
        } else {
            pendingSeek = nil
        }
        currentTime = pendingSeek ?? 0
        updateNowPlaying()
        loadArtwork()

        offlineSkips = nil
        loadTask = Task { [weak self, supply] in
            // a downloaded episode plays from the download, with its saved subtitles and skip times
            if let local = await DownloadStore.shared.localStream(for: anime, episode: episode, mode: mode) {
                guard let self, !Task.isCancelled else { return }
                self.offlineSkips = local.skips
                self.begin(local.info, episode: episode)
                return
            }
            do {
                let info = try await supply.stream(episode, anime, mode, fresh)
                // whether it plays through the loopback (disguised segments), before it's opened;
                // its other servers looked at meanwhile, for switching to them
                await StreamRoute.decide(info)
                Task { for fallback in info.fallbacks.prefix(3) { await StreamRoute.decide(fallback) } }
                guard let self, !Task.isCancelled else { return }
                self.begin(info, episode: episode)
            } catch is CancellationError {
                // replaced by another load
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed(ProviderError(error))
            }
        }
    }

    private func begin(_ info: StreamInfo, episode: Episode, switchingServer: Bool = false) {
        // the same server's stream, opened again: its subtitles are the ones already up
        let sameSubtitles = !cues.isEmpty && stream?.server == info.server && stream?.source == info.source
            && stream?.subtitles.map(\.label) == info.subtitles.map(\.label)
        stream = info
        serverRun = LocalStreamServer.shared.run
        streamDate = info.fromCache ? .now - 150 : .now
        standbyTask?.cancel()
        standby = nil
        needsReopening = false
        jump = nil
        stuck = nil
        steadySeconds = 0
        // a new item has its own tracks: the stream's own subtitles are chosen for it afresh
        inStreamSubtitles = nil
        // loaded ahead by the show page (or near the end of the last episode), when it was
        let asset = PreparedAssets.asset(for: info)
        let item = AVPlayerItem(asset: asset)
        item.textStyleRules = Self.trackStyle
        applyQuality(to: item)
        chooseAudio(in: item, of: asset)
        keepItsOwnSubtitlesOff(in: item, of: asset)
        observe(item)
        player.replaceCurrentItem(with: item)
        if pendingSeek == nil { player.play() }
        watchStartUp()

        // hianime streams reveal the show's MAL id: keep it, so a later failure can fall back to
        // the MAL-keyed player and AniSkip works from the start next time
        if anime.malID == nil, let malID = info.malID { request.anime.malID = malID }
        if !info.isOffline, !switchingServer, info.source != episode.source {
            flash("Playing from \(info.source.name)")
        }
        history.record(anime, episode: episode, mode: mode)
        subtitleDelay = SubtitleTiming.saved(showID: anime.id, source: info.source)
        showsTrack = false
        if !sameSubtitles { loadSubtitles(for: info) } else { trackSubtitles() }
        if !switchingServer { loadSkipTimes(for: info, episode: episode) }
    }

    /// Sub plays the original audio and Dub the English, whatever the stream marks as its
    /// default: some streams carry both and default to English (see `AudioLanguage`). The
    /// player prefers the mode's language from the start; once the stream's tracks are known,
    /// the right one is chosen outright.
    private func chooseAudio(in item: AVPlayerItem, of asset: AVURLAsset) {
        let mode = self.mode
        AudioSelection.prefer(mode, in: player)
        audioTask?.cancel()
        audioTask = Task { [weak self] in
            let result = await AudioSelection.apply(mode, to: item, of: asset)
            guard !Task.isCancelled, result.contradicts else { return }
            self?.flash(mode == .sub ? "This copy only has English audio" : "This copy has no English audio")
        }
    }

    private func observe(_ item: AVPlayerItem) {
        item.publisher(for: \.presentationSize)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in
                if size.width > 0, size.height > 0, self?.videoSize != size { self?.videoSize = size }
            }
            .store(in: &itemObservers)

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.itemStatusChanged(status) }
            .store(in: &itemObservers)

        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.didPlayToEnd() }
            .store(in: &itemObservers)

        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.recover() else { return }
                self.phase = .failed(.network("The stream stopped unexpectedly"))
            }
            .store(in: &itemObservers)
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status) {
        guard let item = player.currentItem else { return }
        switch status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 { duration = seconds }
            phase = .playing
            awaitsPicture = false
            if let target = pendingSeek {
                pendingSeek = nil
                currentTime = target
                resume(at: target)
            }
            updateNowPlaying()
        case .failed:
            guard !recover() else { return }
            phase = .failed(.network(item.error?.localizedDescription ?? "Playback failed"))
        default:
            break
        }
    }

    /// Jumps to `target` and plays from there. It plays at once (it carries on from the target
    /// as soon as the jump lands) rather than waiting for the jump to say it's done: a jump
    /// that never said so left the episode paused. A jump interrupted short of its target
    /// (unless by you) jumps again; and an episode found paused a few seconds on, though you
    /// didn't pause it, plays.
    private func resume(at target: Double, tries: Int = 2) {
        guard let current = player.currentItem else { return }
        let item = ObjectIdentifier(current), seeks = seeksByYou
        // land on a keyframe up to 3 s early instead of decoding forward to the exact frame:
        // playback starts much sooner and you see a little of what you'd seen
        jump(to: target, before: CMTime(seconds: 3, preferredTimescale: 600), after: .zero) { [weak self] finished in
            guard let self, !finished, tries > 1, self.seeksByYou == seeks,
                  self.player.currentItem.map({ ObjectIdentifier($0) }) == item,
                  self.player.currentTime().seconds < target - 5
            else { return }
            self.resume(at: target, tries: tries - 1)
        }
        guard tries == 2 else { return }
        pausedByYou = false
        player.play()
        resumeCheck?.cancel()
        resumeCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled, self.player.currentItem.map({ ObjectIdentifier($0) }) == item, !self.pausedByYou,
                  self.player.timeControlStatus == .paused, self.phase == .playing
            else { return }
            self.player.play()
        }
    }

    /// The stream came from a few minutes ago and didn't play: fetch a fresh one, keeping the
    /// position. False when it was already fresh.
    private func refetchIfStale() -> Bool {
        guard stream?.fromCache == true, !retriedFresh else { return false }
        retriedFresh = true
        let position = pendingSeek ?? (currentTime > 5 ? currentTime : nil)
        load(resume: false, startAt: position, fresh: true, isRecovery: true)
        return true
    }

    /// The stream failed or stalled: a kept link is fetched again, then the source's other
    /// servers are tried, then (once per episode) the stream is resolved afresh, since video
    /// hosts sometimes fail a first request and answer the next. False when nothing's left.
    private func recover() -> Bool {
        // links that have had time to run out are fetched again before trying elsewhere
        if !retriedFresh, stream?.isOffline == false, Date.now.timeIntervalSince(streamDate) > Self.linkAge {
            retriedFresh = true
            load(resume: false, startAt: place, fresh: true, isRecovery: true)
            return true
        }
        if refetchIfStale() || switchServer() { return true }
        guard !retriedFresh, !(stream?.isOffline ?? false) else { return false }
        retriedFresh = true
        let position = pendingSeek ?? (currentTime > 5 ? currentTime : nil)
        flash("Reconnecting…")
        load(resume: false, startAt: position, fresh: true, isRecovery: true)
        return true
    }

    /// A stream that hasn't become ready in time counts as failed (AVPlayer can wait on an
    /// unresponsive host far longer), so the player moves on instead of spinning: sooner when
    /// there's another server to move on to and this one hasn't said a word (one that has is
    /// only slow, as another would be). With no network, it waits for that.
    private func watchStartUp() {
        generation += 1
        let current = generation, asset = player.currentItem?.asset
        startWatchdog?.cancel()
        startWatchdog = Task { [weak self] in
            var hasAnswered = false
            let listening = Task { if let asset, (try? await asset.load(.isPlayable)) != nil { hasAnswered = true } }
            defer { listening.cancel() }
            try? await Task.sleep(for: .seconds(9))
            if hasAnswered || self?.canSwitchServer != true { try? await Task.sleep(for: .seconds(11)) }
            guard let self, !Task.isCancelled, self.generation == current, self.phase == .loading, !self.isOffline else { return }
            if !self.recover() { self.phase = .failed(.network("The stream didn't start. Try another source.")) }
        }
    }

    private func didPlayToEnd() {
        saveProgress()
        if sleep == .endOfEpisode {
            setSleep(.off)
            showControls(autoHide: false)
            flash("Paused by the sleep timer")
        } else if autoplayNext, hasNext, !staysHere {
            next()
        } else {
            showControls(autoHide: false)
        }
    }

    // MARK: Transport

    func togglePlay() {
        if player.timeControlStatus != .paused {
            pausedByYou = true
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 1 { seek(to: 0) }
            playNow()
        }
        showControls()
    }

    /// `byYou`: you moved it (a skip button, the scrubber, the lock screen), so wherever it is
    /// now is your place; the automatic intro skip isn't you.
    func seek(to seconds: Double, byYou: Bool = true) {
        if byYou {
            resumedFrom = nil
            seeksByYou += 1
        }
        var target = max(seconds, 0)
        if duration > 0 { target = min(target, duration - 0.5) }
        currentTime = target
        if phase != .playing {
            // not open yet: it opens there
            pendingSeek = target
            return updateNowPlaying()
        }
        jump(to: target, before: .zero, after: CMTime(seconds: 0.25, preferredTimescale: 600))
        updateCaption(at: target)
        updateSkip()
        updateNowPlaying()
    }

    /// `quietly`: by tapping the picture, which leaves the controls as they are.
    func skip(by delta: Double, quietly: Bool = false) {
        seek(to: currentTime + delta)
        if !quietly { showControls() }
    }

    func beginScrub() {
        scrubTime = currentTime
        isScrubbing = true
        hideTask?.cancel()
        if let stream { preview.open(stream) }
    }

    func scrub(to seconds: Double) {
        scrubTime = min(max(seconds, 0), max(duration, 0))
        preview.show(scrubTime)
    }

    func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        preview.rest()
        seek(to: scrubTime)
        showControls()
    }

    /// The pointer's on the time line (nothing's moved yet): the picture there.
    private(set) var peekTime: Double?

    func peek(at seconds: Double?) {
        guard seconds != peekTime else { return }
        peekTime = seconds
        guard let seconds, let stream, !isScrubbing else {
            if seconds == nil, !isScrubbing { preview.rest() }
            return
        }
        preview.open(stream)
        preview.show(min(max(seconds, 0), max(duration, 0)))
    }

    func performSkip() {
        guard let interval = activeSkip else { return }
        skippedIntervals.insert(interval)
        seek(to: interval.end)
    }

    // MARK: Speed

    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value // what `play()` plays at, on every episode from here
        if player.timeControlStatus != .paused, !isFast { player.rate = value }
        updateNowPlaying()
    }

    /// Twice as fast for as long as a finger's held on the picture.
    func beginFast() {
        guard phase == .playing, player.timeControlStatus != .paused, !isFast else { return }
        isFast = true
        player.rate = max(2, speed)
    }

    func endFast() {
        guard isFast else { return }
        isFast = false
        if player.timeControlStatus != .paused { player.rate = speed }
    }

    // MARK: Sleep timer

    enum SleepTimer: Hashable { case off, minutes(Int), endOfEpisode }

    /// `minute`: how long one is (the tests' are shorter).
    func setSleep(_ timer: SleepTimer, minute: Duration = .seconds(60)) {
        sleep = timer
        sleepTask?.cancel()
        guard case .minutes(let minutes) = timer else { return }
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: minute * minutes)
            guard let self, !Task.isCancelled else { return }
            self.sleep = .off
            self.pausedByYou = true
            self.player.pause()
            self.flash("Paused by the sleep timer")
        }
    }

    // MARK: Up next

    var upNext: Episode? { showsUpNext && hasNext ? episodes[index + 1] : nil }
    /// Seconds until the next episode plays by itself (nil: it won't).
    var upNextCountdown: Int? {
        autoplayNext && sleep != .endOfEpisode && duration > 0 ? max(Int(((duration - currentTime) / Double(speed)).rounded(.up)), 0) : nil
    }

    /// The card's closed: the credits play out, and it stays here.
    func dismissUpNext() {
        staysHere = true
        showsUpNext = false
    }

    /// The ending that runs to the end of the video (nothing after it to miss).
    private var lastEnding: AniSkip.Interval? { skipIntervals.first { $0.slot == 1 && $0.end >= duration - 30 } }

    private func updateUpNext() {
        let starts = min(duration - 20, lastEnding?.start ?? .infinity)
        let shows = hasNext && !staysHere && duration > 120 && currentTime >= max(starts, duration / 2)
        if shows != showsUpNext { showsUpNext = shows }
    }

    private func updateBuffered() {
        guard let item = player.currentItem else { return }
        let now = player.currentTime().seconds
        let until = item.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= now + 1 && $0.end.seconds >= now }?.end.seconds ?? now
        if until.isFinite, abs(until - bufferedUntil) > 0.5 { bufferedUntil = until }
    }

    // MARK: AirPlay

    /// To a TV, or back: a stream passed on by the phone's own server can't be reached from the
    /// TV, so it's opened straight from its host there, and through the phone again after.
    private func routeChanged() {
        let airPlaying = StreamRoute.airPlaying
        guard airPlaying != isAirPlaying else { return }
        isAirPlaying = airPlaying
        guard let stream, !stream.isOffline, phase == .playing, let url = (player.currentItem?.asset as? AVURLAsset)?.url,
              url != StreamRoute.address(for: stream) else { return }
        swapToSameStream()
    }

    func setQuality(_ height: Int) {
        quality = height
        if let item = player.currentItem { applyQuality(to: item) }
    }

    /// Caps the adaptive stream instead of switching URLs, so separate audio renditions keep working.
    private func applyQuality(to item: AVPlayerItem) {
        guard quality > 0,
              let variant = variants.first(where: { $0.height > 0 && $0.height <= quality }) ?? variants.last,
              variant.height > 0
        else {
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
            return
        }
        let width = variant.width > 0 ? variant.width : variant.height * 16 / 9
        item.preferredMaximumResolution = CGSize(width: width, height: variant.height)
        item.preferredPeakBitRate = variant.bandwidth > 0 ? Double(variant.bandwidth) * 1.05 : 0
    }

    // MARK: Subtitles

    func setSubtitlesEnabled(_ enabled: Bool) {
        subtitlesEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Prefs.subtitlesEnabled)
        if let shown = inStreamSubtitles, let item = player.currentItem {
            item.select(enabled ? shown.option : nil, in: shown.group)
        }
        if enabled, subtitlesUnfound, let info = stream { loadSubtitles(for: info) }
        updateCaption()
        trackSubtitles()
    }

    /// A track picked by hand: it, or a word that it didn't load.
    func selectSubtitle(_ track: SubtitleTrack) {
        guard let info = stream else { return }
        selectedSubtitle = track
        // the app draws this one: the stream's own, if they were showing, go
        if let shown = inStreamSubtitles, let item = player.currentItem { item.select(nil, in: shown.group) }
        inStreamSubtitles = nil
        subtitlesUnfound = false
        setSubtitlesEnabled(true)
        subtitleTask?.cancel()
        dropASSRenderer()
        cues = []
        activeCues = []
        subtitleTask = Task { [weak self] in
            let loaded = await Subtitles.load(track.url, for: info)
            guard let self, !Task.isCancelled else { return }
            guard !loaded.cues.isEmpty else {
                self.flash("\(track.label) subtitles didn't load" + (loaded.problem.map { ": \($0)" } ?? ""))
                return
            }
            await self.present(loaded, as: track, for: info)
        }
    }

    /// Loaded subtitles on screen, as their makers styled them. WebVTT is nearly always a
    /// conversion that lost every sign's place, size and colours: its styled original is looked
    /// for (see `Catalog.styledSubtitles`), and the plain lines show only if that takes more than
    /// a moment, until it's in.
    private func present(_ loaded: Subtitles.Fetched, as track: SubtitleTrack, for info: StreamInfo) async {
        guard !Subtitles.isASS(loaded.body) else { return show(loaded) }
        let meanwhile = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            self?.show(loaded)
        }
        let (episode, anime, mode) = (self.episode, self.anime, self.mode)
        let ready = await withTaskCancellationHandler { () -> (file: Subtitles.Fetched, renderer: ASSRenderer)? in
            guard let styled = await Catalog.styledSubtitles(like: loaded.cues, as: track, for: info, episode: episode, of: anime, mode: mode),
                  let renderer = await Self.renderer(for: styled.body)
            else { return nil }
            return (styled, renderer)
        } onCancel: {
            meanwhile.cancel()
        }
        meanwhile.cancel()
        guard !Task.isCancelled else { return }
        guard let ready else {
            if cues.isEmpty { show(loaded) }
            return
        }
        // in one step: the plain lines go as the styled ones come
        dropASSRenderer()
        cues = ready.file.cues
        assRenderer = ready.renderer
        updateCaption()
        trackSubtitles()
        if info.isOffline { DownloadStore.shared.keepSubtitles(ready.file.body, for: anime, episode: episode, mode: mode) }
    }

    private func show(_ loaded: Subtitles.Fetched) {
        cues = loaded.cues
        useASSRenderer(for: loaded.body)
        updateCaption()
        trackSubtitles()
    }

    /// Reads an ASS file for drawing, off the main thread.
    private static func renderer(for body: String) async -> ASSRenderer? {
        await Task.detached(priority: .userInitiated) { ASSRenderer(content: body) }.value
    }

    /// The stream's subtitles as they'll show: the English tracks tried in turn (a full one
    /// before signs and songs) until one loads with dialogue in it (see `Subtitles`); failing
    /// that, subtitles inside the stream itself; failing that, a word that there are none,
    /// rather than "on" with nothing on screen.
    private func loadSubtitles(for info: StreamInfo) {
        subtitleTask?.cancel()
        dropASSRenderer() // another server's file: not the last one's lines until it's in
        subtitlesUnfound = false
        cues = []
        activeCues = []
        selectedSubtitle = Subtitles.ranked(info.subtitles).first
        let tracks = info.subtitles
        subtitleTask = Task { [weak self] in
            let found = await Subtitles.find(for: info)
            guard let self, !Task.isCancelled else { return }
            if let track = found.track {
                // (another server's stands in for this one's: its menu shows its own)
                self.selectedSubtitle = tracks.contains(track) ? track : Subtitles.ranked(tracks).first
                await self.present(.init(cues: found.cues, body: found.body), as: track, for: info)
            } else if await self.showInStreamSubtitles(), !Task.isCancelled {
                self.selectedSubtitle = nil // the player draws these itself
            } else if !Task.isCancelled {
                self.selectedSubtitle = nil
                self.subtitlesUnfound = !self.subtitlesEnabled
                // off, they aren't missed: playback isn't moved to another copy for them
                if self.subtitlesEnabled, !tracks.isEmpty, self.mode == .sub, !info.isOffline {
                    self.recoverSubtitles(problem: found.problem)
                }
            }
        }
    }

    /// Sub's subtitles didn't load from this copy: another source's copy whose subtitles do
    /// (or that has them burned in), from where you are, saying why. Once an episode.
    private func recoverSubtitles(problem: String?) {
        let from = currentSource, episode = self.episode, show = anime
        let why = problem.map { " (\($0))" } ?? ""
        guard subtitleRecoveryFor != episode.number else {
            flash("\(from.name)'s subtitles didn't load\(why)")
            return
        }
        subtitleRecoveryFor = episode.number
        flash("\(from.name)'s subtitles didn't load\(why): finding another copy…")
        sourceTask?.cancel()
        sourceTask = Task { [weak self] in
            for target in Catalog.order(for: show, preferring: from) where target != from {
                guard let result = try? await Catalog.stream(on: target, for: episode, of: show, mode: .sub),
                      !Task.isCancelled
                else { continue }
                let shows: Bool
                if target.burnsInSubtitles {
                    shows = true
                } else {
                    let found = await Subtitles.find(for: result.info)
                    shows = found.track != nil
                }
                guard shows, let self, !Task.isCancelled, self.episode.number == episode.number else { continue }
                if self.adopt(result, from: target, at: self.whereYouAre) {
                    self.flash("Playing from \(target.name): \(from.name)'s subtitles didn't load")
                    return
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.flash("No other copy has subtitles that load\(why)")
        }
    }

    /// An ASS file is drawn by the ASS renderer, everything it says; WebVTT and SRT by the
    /// app's own overlay. The renderer reads the file off the main thread; if it can't, the
    /// overlay draws it.
    private func useASSRenderer(for body: String) {
        dropASSRenderer()
        guard Subtitles.isASS(body) else { return }
        let episode = self.episode.number
        isPreparingASS = true
        assTask = Task { [weak self] in
            let renderer = await Self.renderer(for: body)
            guard let self, !Task.isCancelled, self.episode.number == episode else { return }
            self.assRenderer = renderer
            self.isPreparingASS = false
        }
    }

    private func dropASSRenderer() {
        assTask?.cancel()
        assRenderer = nil
        isPreparingASS = false
    }

    /// The subtitles' clock: where playback is (as the picture shows it), or where you're
    /// scrubbing, less the subtitle timing.
    func subtitleTime() -> Double {
        let now = player.currentTime().seconds
        return (isScrubbing ? scrubTime : (now.isFinite ? now : currentTime)) - subtitleDelay
    }

    /// The stream's own subtitles and captions stay off unless the app chooses them (when it
    /// has none of its own to draw, see `showInStreamSubtitles`). Left to itself, iOS turns them
    /// on by its own subtitle settings (Automatic shows them when the audio isn't in your
    /// language, or the sound is off; "Closed Captions + SDH" always): drawn over the app's
    /// subtitles, a second set of lines on screen.
    /// (iOS can choose again later, when the audio track changes: each change is looked at.)
    private func keepItsOwnSubtitlesOff(in item: AVPlayerItem, of asset: AVURLAsset) {
        Task { [weak self] in
            guard let group = try? await asset.loadMediaSelectionGroup(for: .legible), group.allowsEmptySelection,
                  let self, self.player.currentItem === item
            else { return }
            self.holdSubtitleChoice(in: item, group: group)
            NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification, object: item)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.holdSubtitleChoice(in: item, group: group) }
                .store(in: &self.itemObservers)
        }
    }

    /// Nothing of the stream's own on screen unless the app chose it.
    private func holdSubtitleChoice(in item: AVPlayerItem, group: AVMediaSelectionGroup) {
        guard player.currentItem === item,
              !(subtitlesEnabled && inStreamSubtitles != nil), !showsTrack,
              item.currentMediaSelection.selectedMediaOption(in: group) != nil
        else { return }
        item.select(nil, in: group)
    }

    /// The stream's own English subtitles (not forced ones), shown by the player itself (once
    /// they're on). False when it has none.
    private func showInStreamSubtitles() async -> Bool {
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset,
              let group = try? await asset.loadMediaSelectionGroup(for: .legible),
              let english = group.options.first(where: { option in
                  let tag = (option.extendedLanguageTag ?? option.locale?.identifier ?? "").lowercased()
                  return tag.hasPrefix("en") && !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
              }),
              player.currentItem === item
        else { return false }
        inStreamSubtitles = (group, english)
        if subtitlesEnabled { item.select(english, in: group) }
        return true
    }

    // MARK: Subtitles in picture in picture

    /// The window has only what the player itself draws: there, SciRoo's lines are given to it as
    /// a track of the stream (see `SubtitleTrackFile`); back in the app they're drawn as they were
    /// made, and the track's off.
    private func trackSubtitles() {
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset, LocalStreamServer.trackedID(asset.url) != nil else { return }
        let wanted = isPictureInPictureActive && subtitlesEnabled && !cues.isEmpty && inStreamSubtitles == nil
        guard wanted || showsTrack else { return }
        showsTrack = wanted
        trackTask?.cancel()
        // changed since the player last read them: a copy it hasn't
        let lines = TrackLines(cues: cues, delay: subtitleDelay)
        if wanted, trackLines != lines || trackItem !== item {
            trackCopy = trackItem === item ? (trackCopy + 1) % SubtitleTrackFile.copies : 0
            (trackLines, trackItem) = (lines, item)
            LocalStreamServer.shared.setLines(lines.cues, delay: lines.delay, seconds: duration > 0 ? duration : 7200, copy: trackCopy, for: asset.url)
        }
        let language = SubtitleTrackFile.language(trackCopy)
        trackTask = Task { [weak self] in
            guard let group = try? await asset.loadMediaSelectionGroup(for: .legible), let self, !Task.isCancelled, self.player.currentItem === item else { return }
            if wanted {
                guard let option = group.options.first(where: { $0.extendedLanguageTag == language }) else { return }
                item.select(option, in: group)
            } else {
                item.select(nil, in: group)
            }
        }
    }

    private struct TrackLines: Equatable {
        let cues: [WebVTT.Cue]
        let delay: Double
    }

    /// Larger than iOS would have them (a share of the picture's height): the window's small.
    private static let trackStyle: [AVTextStyleRule] = [AVTextStyleRule(textMarkupAttributes: [
        kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, 1.0, 1.0, 1.0],
        kCMTextMarkupAttribute_BackgroundColorARGB as String: [0.0, 0.0, 0.0, 0.0],
        kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String: [0.0, 0.0, 0.0, 0.0],
        kCMTextMarkupAttribute_CharacterEdgeStyle as String: kCMTextMarkupCharacterEdgeStyle_Uniform as String,
        kCMTextMarkupAttribute_BoldStyle as String: true,
        kCMTextMarkupAttribute_BaseFontSizePercentageRelativeToVideoHeight as String: 8.5,
    ])].compactMap { $0 }

    private func tickSubtitles(_ seconds: Double) {
        guard seconds.isFinite, !isScrubbing, pendingSeek == nil, jump == nil, !cues.isEmpty else { return }
        updateCaption(at: seconds)
    }

    /// The lines for `time` (the player's own position when not given; where you're scrubbing
    /// while you scrub), shifted by the show's subtitle timing.
    private func updateCaption(at time: Double? = nil) {
        let clock: Double
        if isScrubbing {
            clock = scrubTime
        } else if let time {
            clock = time
        } else {
            let now = player.currentTime().seconds
            clock = now.isFinite && pendingSeek == nil ? now : currentTime
        }
        let now = subtitlesEnabled ? WebVTT.active(at: clock - subtitleDelay, in: cues) : []
        if now.contains(where: { $0.look.isAnimated }) { subtitleClock = clock - subtitleDelay }
        if now != activeCues {
            activeCues = now
            let played = player.currentTime().seconds
            if played.isFinite, !isScrubbing {
                captionChanges.append(played - subtitleDelay)
                if captionChanges.count > 200 { captionChanges.removeFirst(captionChanges.count - 200) }
            }
        }
    }

    // MARK: Subtitle timing

    /// Subtitles a step later (positive) or earlier (negative): for a file that's off from its
    /// video, remembered for this show on this source.
    func nudgeSubtitles(by step: Double) { setSubtitleDelay(subtitleDelay + step) }

    func setSubtitleDelay(_ value: Double) {
        subtitleDelay = SubtitleTiming.normalized(value)
        SubtitleTiming.save(subtitleDelay, showID: anime.id, source: currentSource)
        updateCaption()
        trackSubtitles()
        flash(subtitleDelay == 0 ? "Subtitles on time" : "Subtitles \(SubtitleTiming.describe(subtitleDelay))")
    }

    // MARK: AniSkip

    /// AniSkip needs the MAL id: the stream's (hianime, Miruro), the show's (learned earlier),
    /// or AniList's by title (AnimeHeaven and AnimeGG give none). A found id is kept with the show.
    private func loadSkipTimes(for info: StreamInfo, episode: Episode) {
        if let saved = offlineSkips, !saved.isEmpty {
            rawSkipIntervals = saved
            skipIntervalsDuration = -1
            updateSkip()
            return
        }
        guard let number = episode.integerNumber else { return }
        let known = info.malID ?? anime.malID
        let show = anime
        skipTask = Task { [weak self, supply] in
            var malID = known
            if malID == nil { malID = await supply.malID(show) }
            guard let malID, !Task.isCancelled else { return }
            let intervals = await supply.skips(malID, number)
            guard let self, !Task.isCancelled else { return }
            if self.anime.malID == nil {
                self.request.anime.malID = malID
                self.history.record(self.anime, episode: episode, mode: self.mode)
            }
            self.rawSkipIntervals = intervals
            self.skipIntervalsDuration = -1
            self.updateSkip()
        }
    }

    private func updateSkip() {
        // re-pick once the real duration is known (see AniSkip.select)
        if skipIntervalsDuration != duration {
            skipIntervalsDuration = duration
            skipIntervals = AniSkip.select(rawSkipIntervals, duration: duration)
        }
        updateUpNext()
        let interval = skipIntervals.first { $0.contains(currentTime) && !skippedIntervals.contains($0) }
        if let interval, autoSkip {
            skippedIntervals.insert(interval)
            flash(interval.kind == .ending || interval.kind == .mixedEnding ? "Skipped ending" : "Skipped \(interval.kind == .recap ? "recap" : "opening")")
            seek(to: interval.end, byYou: false)
            return
        }
        // over an ending with nothing after it, the next episode's card is the way on
        let visible = showSkipButtons && !(showsUpNext && interval == lastEnding) ? interval : nil
        if visible != activeSkip { activeSkip = visible }
    }

    // MARK: Periodic updates

    private func tick(_ seconds: Double) {
        noticeLanding(at: seconds)
        guard seconds.isFinite, !isScrubbing, pendingSeek == nil, jump == nil else { return }
        currentTime = seconds
        if duration <= 0, let total = player.currentItem?.duration.seconds, total.isFinite, total > 0 {
            duration = total
        }
        updateCaption(at: seconds)
        updateSkip()
        updateBuffered()
        if abs(seconds - lastSavedTime) >= 5 { saveProgress() }
        prefetchNextIfNearEnd()
    }

    /// In the last three minutes, fetch the next episode's stream so autoplay starts at once.
    private func prefetchNextIfNearEnd() {
        guard !prefetchedNext, hasNext, duration > 0, currentTime > duration - 180 else { return }
        prefetchedNext = true
        let next = episodes[index + 1], show = anime, mode = self.mode
        Task(priority: .utility) { [supply] in
            // the stream, then its playlist: autoplay starts as if it were already loading
            guard let info = try? await supply.stream(next, show, mode, false) else { return }
            await PreparedAssets.prepare(info)
        }
    }

    private func timeControlStatusChanged(_ status: AVPlayer.TimeControlStatus) {
        let playing = status != .paused
        if playing != isPlaying { isPlaying = playing }
        let buffering = status == .waitingToPlayAtSpecifiedRate
        if buffering != isBuffering { isBuffering = buffering }
        if playing {
            scheduleAutoHide()
        } else {
            saveProgress()
            showControls(autoHide: false)
        }
        updateNowPlaying()
    }

    private func saveProgress() {
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let position = jump?.target ?? player.currentTime().seconds
        let total = duration > 0 ? duration : item.duration.seconds
        guard position.isFinite, total.isFinite, total > 0, position > 1 else { return }
        // a clip of a few seconds isn't the episode (a site's placeholder): it isn't watched
        guard total >= 30 else { return }
        if let place = resumedFrom {
            // not back at the place it resumed at (and you didn't go back): keep that place
            guard position >= place - 15 else { return }
            resumedFrom = nil
        }
        lastSavedTime = position
        history.updateProgress(for: anime, episode: episode, position: position, duration: total)
    }

    // MARK: Chrome

    /// How the picture shares a tall screen, or (`isHalf`) its half of a folded one; nil on a wide one,
    /// where the controls go over it (and go by themselves, as they don't with nothing under them).
    func setStanding(_ layout: StandingLayout?, isHalf: Bool = false) {
        let old = isHalf ? halfStanding : wholeStanding
        guard layout != old else { return }
        if isHalf { halfStanding = layout } else { wholeStanding = layout }
        guard isHalf != controlsOverlaid, (old != nil) != (layout != nil) else { return }
        if layout != nil {
            closeEpisodes(showingControls: false)
            dropEpisodeList() // (there's a list under the picture)
        }
        showControls(autoHide: controlsOverlaid)
    }

    func setControlsOverlaid(_ overlaid: Bool) {
        controlsOverlaid = overlaid
        showsEpisodes = false // (folded: the panel has them)
        leaveTask?.cancel()
        episodesAreLeaving = false
        endLinger()
        dropEpisodeList()
        showControls(autoHide: overlaid)
    }

    func hideControls() {
        guard controlsVisible, controlsOverlaid else { return }
        hideTask?.cancel()
        controlsVisible = false
    }

    /// The episodes in place of the controls: those and the clock go first, and a few frames later
    /// the picture and the list move, all at once and with nothing else to do. (iOS lays the whole
    /// screen out again as its clock goes, which takes longer than a frame has: with everything in
    /// one go, the slide began with a stop.)
    func openEpisodes() {
        guard controlsOverlaid, standing == nil, !showsEpisodes else { return } // (a tall screen has them already)
        hideTask?.cancel()
        menuTask?.cancel()
        listTask?.cancel()
        lingerTask?.cancel()
        leaveTask?.cancel()
        episodesAreLeaving = false
        showsEpisodes = true
        if controlsVisible { controlsLinger = true }
        controlsVisible = false
        let isReady = hasEpisodeList
        hasEpisodeList = true
        listTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isReady ? 0.07 : 0.12)) // (sooner than it was made ready: it's made now)
            if let self, !Task.isCancelled, self.showsEpisodes { self.episodesAreIn = true }
        }
        lingerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { self?.endLinger() }
        }
    }

    private func endLinger() {
        lingerTask?.cancel()
        if controlsLinger { controlsLinger = false }
    }

    /// The list made while the controls are up and nothing's moving, before you ask for it.
    private func readyEpisodes() {
        guard controlsOverlaid, standing == nil, !hasEpisodeList else { return }
        listTask?.cancel()
        listTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard let self, !Task.isCancelled, self.controlsOverlaid, self.standing == nil, !self.isScrubbing else { return }
            self.hasEpisodeList = true
        }
    }

    /// Out of sight and laid out for another screen: made afresh, not moved about with it.
    func dropEpisodeList() {
        guard !showsEpisodes else { return }
        listTask?.cancel()
        episodesAreIn = false
        hasEpisodeList = false
        if controlsVisible { readyEpisodes() }
    }

    /// Back to the picture: with the controls the list was opened from, or straight to the
    /// episode that was picked.
    func closeEpisodes(showingControls: Bool = true) {
        guard showsEpisodes else { return }
        showsEpisodes = false
        episodesAreIn = false
        episodesAreLeaving = true
        menuTask?.cancel()
        leaveTask?.cancel()
        // the picture first, then the controls on it (and the clock, where the list's title was):
        // made mid-way, they held the slide up
        leaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.45))
            guard let self, !Task.isCancelled else { return }
            self.episodesAreLeaving = false
            if showingControls { self.showControls() }
        }
    }

    /// Picked from the list: that episode, and the list goes a few frames after it has begun to load
    /// (letting go of one and asking for another takes longer than a frame has too).
    func pickEpisode(at offset: Int) {
        guard offset != index else { return closeEpisodes(showingControls: false) }
        play(at: offset)
        listTask?.cancel()
        listTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.07))
            if !Task.isCancelled { self?.closeEpisodes(showingControls: false) }
        }
    }

    func toggleControls() {
        if controlsVisible && controlsOverlaid {
            hideControls()
        } else {
            showControls()
        }
    }

    func showControls(autoHide: Bool = true) {
        guard !showsEpisodes else { return } // (the next episode starting under the list, say)
        if !controlsVisible { controlsVisible = true }
        if controlsLinger { controlsLinger = false } // (they never went)
        readyPreview()
        readyEpisodes()
        if autoHide { scheduleAutoHide() } else { hideTask?.cancel() }
    }

    /// The scrubber's picture made ready while the controls are up (once the episode itself is
    /// playing well, and not to save the battery).
    private func readyPreview() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            guard let self, !Task.isCancelled, self.controlsVisible, !self.isBuffering, let stream = self.stream, self.duration > 0,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            self.preview.open(stream, at: self.currentTime)
            self.preview.rest()
        }
    }

    /// A menu or list over the controls opened or closed.
    func menuOpened(_ isOpen: Bool) {
        openMenus = max(openMenus + (isOpen ? 1 : -1), 0)
        menuTask?.cancel()
        if openMenus > 0 {
            hideTask?.cancel()
            isMenuUp = true
        } else {
            scheduleAutoHide()
            menuTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.35))
                if !Task.isCancelled { self?.isMenuUp = false }
            }
        }
    }

    /// A touch reached the player with a menu supposedly up: whatever was open has gone.
    func menusClosed() {
        openMenus = 0
        menuOpened(false)
    }

    func lock() {
        isLocked = true
        controlsVisible = false
        promptUnlock()
    }

    func unlock() {
        isLocked = false
        showsUnlock = false
        showControls()
    }

    /// Shown as it locks, so you know how to unlock it, and at a touch after that.
    func promptUnlock() {
        showsUnlock = true
        unlockTask?.cancel()
        unlockTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.showsUnlock = false }
        }
    }

    /// The controls up for longer than usual, whether or not we hear that they're done with.
    func holdControls() { scheduleAutoHide(after: 20) }

    private func scheduleAutoHide(after seconds: Double = 4) {
        hideTask?.cancel()
        guard controlsOverlaid, controlsVisible, standing == nil, openMenus == 0, !UITesting.holdsControls else { return }
        #if os(macOS)
        guard !pointerIsOnControls else { return }
        #endif
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.isPlaying, !self.isScrubbing, self.controlsOverlaid, self.standing == nil, self.openMenus == 0 else { return }
            self.controlsVisible = false
        }
    }

    #if os(macOS)
    // MARK: A Mac's pointer, keys and volume

    /// SciRoo's own loudness (the Mac's is on its keys), the same for every episode.
    private(set) var volume: Float = UserDefaults.standard.object(forKey: Prefs.volume) as? Float ?? 1
    private(set) var isMuted = false
    @ObservationIgnored private var lastMove = Date.distantPast

    func setVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        if isMuted, volume > 0 { isMuted = false }
        player.volume = volume
        player.isMuted = isMuted
        UserDefaults.standard.set(volume, forKey: Prefs.volume)
    }

    func changeVolume(by step: Float) {
        setVolume(((volume + step) * 10).rounded() / 10)
        flash("Volume \(Int((volume * 100).rounded()))%")
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
        flash(isMuted ? "Muted" : "Volume \(Int((volume * 100).rounded()))%")
    }

    /// It moved over the player: the controls are up for as long as it goes on, and a while after.
    func pointerMoved() {
        let now = Date.now
        if controlsVisible, now.timeIntervalSince(lastMove) < 0.25 { return }
        lastMove = now
        showControls()
        scheduleAutoHide(after: 2.5)
    }

    /// It's on the controls themselves: they stay for as long as it is.
    @ObservationIgnored var pointerIsOnControls = false {
        didSet { if pointerIsOnControls { hideTask?.cancel() } else if oldValue { scheduleAutoHide(after: 2.5) } }
    }

    /// Out of the window: they go sooner.
    func pointerLeft() {
        pointerIsOnControls = false
        scheduleAutoHide(after: 0.8)
    }

    /// Ten seconds by the arrow keys: how far shows where the word on things does, and the controls
    /// stay as they are.
    func keySkip(by delta: Double) {
        skip(by: delta, quietly: true)
        flash(delta > 0 ? "Forward 10 Seconds" : "Back 10 Seconds")
    }

    /// The episodes down the side of the window, the picture beside them.
    var showsSidebar = false
    /// Counts the times you've paused or played it, to show you did.
    private(set) var toggles = 0

    func toggleEpisodes() { if episodes.count > 1 { showsSidebar.toggle() } }

    func toggleByHand() {
        guard phase == .playing else { return }
        togglePlay()
        toggles += 1
    }
    #endif

    /// The stream as text to paste into a report: the episode, its source and server, its
    /// address and the headers its host wants (links are signed: they work for a few hours).
    var streamReport: String {
        guard let stream else { return "" }
        var lines = ["SciRoo stream: \(anime.title), episode \(episode.number) (\(mode.label)), "
                     + "\(stream.source.name)\(stream.server.map { " · \($0)" } ?? "")",
                     stream.master.absoluteString]
        lines += stream.httpHeaders.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        return lines.joined(separator: "\n")
    }

    func flash(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard let self, !Task.isCancelled else { return }
            self.toast = nil
        }
    }

    // MARK: Picture in Picture

    var canUsePictureInPicture: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func togglePictureInPicture() {
        guard let controller = pictureInPicture else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    // MARK: Now Playing & remote commands

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: ["Episode \(episode.number)", episode.title].compactMap { $0 }.joined(separator: " · "),
            MPMediaItemPropertyAlbumTitle: anime.title,
            MPMediaItemPropertyArtist: anime.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(speed),
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork.image }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    /// The episode's still (or the show's poster) on the lock screen and in Control Centre.
    private func loadArtwork() {
        guard let url = episode.thumbnail ?? anime.poster, artwork?.url != url else { return }
        artwork = nil
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let image = await ImagePipeline.shared.image(url, pixels: 960), let self, !Task.isCancelled else { return }
            self.artwork = (url, Self.lockScreenArtwork(image))
            self.updateNowPlaying()
        }
    }

    /// (iOS asks for the picture on a thread of its own)
    private nonisolated static func lockScreenArtwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.changePlaybackRateCommand.supportedPlaybackRates = Self.speeds.map { NSNumber(value: $0) }
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let rate = (event as? MPChangePlaybackRateCommandEvent)?.playbackRate else { return .commandFailed }
            MainActor.assumeIsolated { self?.setSpeed(rate) }
            return .success
        }
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.playNow() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pausedByYou = true
                self?.player.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: 10) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: -10) }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: position) }
            return .success
        }
    }
}
