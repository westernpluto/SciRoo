import SwiftUI

/// Full-screen player.
///
/// iPhone Duo: the controls and the video sit in an *overlay* `ArrangementView`, the pattern Apple
/// recommends for a video with playback controls. On a flat display (closed, fully open, or any
/// other iPhone) the controls float over the video. When the device is partially folded the
/// system moves them to separate halves: video on the top/leading half, a full control panel with
/// the episode list on the bottom/trailing half, like a laptop or a book.
struct PlayerScreen: View {
    let request: PlayerRequest
    let history: HistoryStore

    @State private var model: PlayerModel?
    #if os(macOS)
    @Environment(PlayerPresenter.self) private var presenter
    #else
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                PlayerArrangement(model: model, close: close)
            }
        }
        #if os(macOS)
        .environment(\.colorScheme, .dark)
        .focusedSceneValue(\.player, model)
        .focusedSceneValue(\.playerClose, PlayerClose { if let model { PlayerWindow.stepBack(model, close: close) } })
        #else
        // A full-screen video player is the case Apple names for opting out of vertical bars.
        .toolbarVerticalBehavior(.disabled)
        .preferredColorScheme(.dark)
        #endif
        .onAppear {
            // the same playback if this screen's only been built again (the window rotated)
            let session = PlayerSessions.attach(request, history: history)
            if model !== session { model = session }
            session.start()
        }
        .onDisappear {
            PlayerSessions.detach(request)
        }
        .sheet(item: Binding(get: { model?.sourceNeedingCheck }, set: { model?.sourceNeedingCheck = $0 })) { source in
            // a source switched to in the player that Cloudflare wants checked: check, then switch
            CloudflareChallengeView(source: source) {
                model?.switchSource(to: source)
            }
        }
    }

    private func close() {
        PlayerSessions.end(request)
        #if os(macOS)
        PlayerWindow.leaveFullScreen()
        presenter.request = nil
        #else
        dismiss()
        #endif
    }
}

/// Playback outlives the screen showing it: SwiftUI may build a player screen again (rotating
/// the phone moves the system's bars, and can rebuild what's under them), and the new screen
/// carries on with the same player, where it was, instead of starting the episode over. It
/// stops when you close it, or when no screen has shown it for a moment.
@MainActor
enum PlayerSessions {
    private static var sessions: [UUID: (model: PlayerModel, screens: Int)] = [:]

    static func attach(_ request: PlayerRequest, history: HistoryStore) -> PlayerModel {
        if var session = sessions[request.session] {
            session.screens += 1
            sessions[request.session] = session
            return session.model
        }
        let model = PlayerModel(request: request, history: history)
        sessions[request.session] = (model, 1)
        return model
    }

    static func detach(_ request: PlayerRequest) {
        let key = request.session
        guard var session = sessions[key] else { return }
        session.screens -= 1
        sessions[key] = session
        guard session.screens <= 0 else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard let current = sessions[key], current.screens <= 0 else { return }
            sessions[key] = nil
            current.model.teardown()
        }
    }

    /// Closed: stops now.
    static func end(_ request: PlayerRequest) {
        sessions.removeValue(forKey: request.session)?.model.teardown(keepingPicture: true)
    }
}

/// Which episode to play in this window. The player's presented from the window's root (see
/// `hostsPlayer`), above the tabs and pages, so nothing rebuilt under it takes it away.
@Observable
final class PlayerPresenter {
    var request: PlayerRequest?
}

extension View {
    /// Presents this window's player (pages ask for it through `PlayerPresenter`).
    func hostsPlayer() -> some View {
        modifier(PlayerHost())
    }
}

private struct PlayerHost: ViewModifier {
    @State private var presenter = PlayerPresenter()
    @State private var quickPlay = QuickPlay()
    @Environment(HistoryStore.self) private var history

    func body(content: Content) -> some View {
        #if os(macOS)
        // all of the window, in place of the page and its bars. (The page isn't disabled under it: its
        // cards never noticed the pointer again after.)
        content
            .accessibilityHidden(presenter.request != nil)
            .overlay {
                if let request = presenter.request {
                    PlayerScreen(request: request, history: history)
                        .id(request.session)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: presenter.request == nil)
            .modifier(Problem(quickPlay: quickPlay))
            .environment(quickPlay)
            .environment(presenter)
        #else
        content
            .modifier(Problem(quickPlay: quickPlay))
            .environment(quickPlay)
            .environment(presenter)
            .fullScreenCover(item: $presenter.request) { request in
                PlayerScreen(request: request, history: history)
            }
        #endif
    }

    private struct Problem: ViewModifier {
        @Bindable var quickPlay: QuickPlay

        func body(content: Content) -> some View {
            content.alert("Can’t Play This Yet", isPresented: Binding(get: { quickPlay.problem != nil }, set: { if !$0 { quickPlay.problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(quickPlay.problem ?? "")
            }
        }
    }
}

struct PlayerArrangement: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        #if os(macOS)
        MacPlayerView(model: model, close: close)
        #else
        ArrangementView {
            WholePane { PlayerControlsView(model: model, close: close) }
        } secondary: {
            WholePane { VideoStageView(model: model, close: close) }
        }
        .arrangementViewStyle(.overlay)
        .modifier(ClockHides(model: model))
        .modifier(PlayerMotion(model: model))
        #endif
    }

    /// All the room there is, whatever's in it. The arrangement asks its two sides for their size again
    /// whenever anything in them changes theirs (the time did, four times a second), and each time
    /// has everything in both look at itself afresh: this answers without asking.
    private struct WholePane: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions(by: .zero)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
        }
    }

    /// (these are what changes as controls and lists come and go, apart from the arrangement: made
    /// again, that tells everything in it to look at itself afresh, down to each line of text)
    private struct PlayerMotion: ViewModifier {
        let model: PlayerModel

        func body(content: Content) -> some View {
            content
                .animation(EpisodesLayout.motion, value: model.episodesAreIn)
                .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
                .animation(.easeInOut(duration: 0.25), value: model.isLocked)
                .animation(.easeInOut(duration: 0.25), value: model.isFailed)
                .animation(.smooth, value: model.controlsOverlaid)
        }
    }

    #if os(iOS)
    private struct ClockHides: ViewModifier {
        let model: PlayerModel

        func body(content: Content) -> some View {
            let immersive = model.controlsOverlaid && !model.controlsVisible
            content
                .statusBarHidden(immersive)
                .persistentSystemOverlays(immersive ? .hidden : .automatic)
        }
    }
    #endif
}

/// The secondary view: the picture, with what goes on it under the controls.
struct VideoStageView: View {
    let model: PlayerModel
    /// Closes the player (a Mac's has a button elsewhere).
    var close: () -> Void = {}

    /// What the player is doing, for VoiceOver (and the UI tests).
    private var status: String {
        switch model.phase {
        case .idle, .loading: "Loading"
        case .failed(let error): "Failed: \(error.localizedDescription)"
        case .playing: model.isBuffering ? "Buffering" : model.isPlaying ? "Playing" : "Paused"
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZStack {
                VideoSurface(model: model, fill: model.fillsScreen)
                    .ignoresSafeArea()
                    .accessibilityLabel("Video, \(model.anime.title), episode \(model.episode.number)")
                    .accessibilityValue(status)
                    .accessibilityIdentifier("player.video")
                StandInStill(model: model)
                PictureShade(model: model)
                PlayerSubtitles(model: model)
                WaitingSpinner(model: model)
            }
            .modifier(MakesRoomForEpisodes(model: model))
        }
        .contentShape(.rect)
        .gesture(MagnifyGesture().onEnded { value in
            withAnimation(.smooth) { model.videoFill = value.magnification > 1 }
        })
        #if os(iOS)
        // folded, this half is the picture's: what goes with it is over all that and not in it (touches of
        // what's in it end where the system's edges begin, and its top buttons are past that)
        .overlay { if !model.controlsOverlaid { StageControls(model: model, close: close) } }
        #endif
    }
}

/// While an episode's on its way: its still, where its picture will be, which dissolves into it.
private struct StandInStill: View {
    let model: PlayerModel

    var body: some View {
        // (always there, and only seen or not: taken away, it shrank as it went)
        Color.black
            .overlay {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let still = model.episode.thumbnail {
                            RemoteImage(url: still) { Color.clear } failure: { Color.clear }
                        } else if let poster = model.anime.poster { // a tall picture: only its colours
                            SoftImage(url: poster)
                        }
                    }
                    .clipped()
                    .overlay { Color.black.opacity(0.25) }
            }
            .ignoresSafeArea()
            .opacity(model.awaitsPicture ? 1 : 0)
            .animation(model.awaitsPicture ? nil : .easeOut(duration: 0.45), value: model.awaitsPicture)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The picture darker behind the controls, under the subtitles (they stay as bright as ever).
private struct PictureShade: View {
    let model: PlayerModel

    var body: some View {
        let isShown = model.isFailed || model.controlsCoverPicture
        ZStack {
            #if os(macOS)
            // (only where the title is: the controls have a ground of their own)
            LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .clear, location: 0.2)], startPoint: .top, endPoint: .bottom)
            if model.isFailed { Color.black.opacity(0.5) }
            #else
            Color.black.opacity(model.isScrubbing ? 0.12 : 0.38)
            LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .clear, location: 0.25),
                                   .init(color: .clear, location: 0.6), .init(color: .black.opacity(0.5), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            #endif
        }
        .ignoresSafeArea()
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: model.isScrubbing)
    }
}

/// Loading, with no play button up to say so.
private struct WaitingSpinner: View {
    let model: PlayerModel

    var body: some View {
        #if os(macOS)
        let isWaiting = model.isBuffering || model.phase == .loading
        #else
        let isWaiting = (model.isBuffering || model.phase == .loading) && !model.controlsCoverPicture && !model.showsStanding
        #endif
        Color.clear
            .frame(width: 60, height: 60)
            .modifier(WaitsVisibly(isWaiting: isWaiting))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

/// On the picture, as the subtitles describe: an ASS file as SciRoo's ASS renderer draws it
/// (everything it says), WebVTT and SRT by the app's own overlay (see `SubtitleOverlay`). They
/// move only when the controls would be over them, and only as far as it takes.
private struct PlayerSubtitles: View {
    let model: PlayerModel
    @AppStorage(Prefs.subtitleScale) private var scale = 1.0
    @State private var screen = Screen()

    nonisolated private struct Screen: Equatable, Sendable {
        var size = CGSize(width: 466, height: 678)
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    private var isCovered: Bool { model.controlsCoverPicture }

    /// How far up the picture's own bottom is covered by the controls.
    private var lift: CGFloat {
        guard isCovered else { return 0 }
        let picture = SubtitleOverlay.pictureRect(video: model.videoSize, in: screen.size, fill: model.fillsScreen)
        // (less the margin the file keeps at the bottom itself: on a phone on its side that much more
        // would put the line behind the buttons in the middle)
        return max(model.coveredBottom + 4 - max(screen.size.height - picture.maxY, 0) - picture.height * 0.06, 0)
    }

    var body: some View {
        Group {
            if model.isPictureInPictureActive {
                EmptyView() // (they're in the window, with the picture)
            } else if let ass = model.assRenderer {
                // (the file's own margins already keep dialogue off the edge)
                ASSSubtitleView(renderer: ass, videoSize: model.videoSize, fill: model.fillsScreen,
                                visible: model.subtitlesEnabled, textScale: scale, bottomInset: lift,
                                time: { [weak model] in model?.subtitleTime() ?? 0 })
                    .ignoresSafeArea()
            } else if !model.isPreparingASS {
                SubtitleLayer(model: model, scale: scale, bottomInset: isCovered ? model.coveredBottom + 4 - screen.bottom : 14,
                              topInset: isCovered ? PlayerMetrics.button + PlayerMetrics.gap * 2 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Screen.self) { proxy in
            let safe = proxy.settledSafeArea, inside = proxy.settledSize
            return Screen(size: CGSize(width: (inside.width + safe.leading + safe.trailing).settled, height: (inside.height + safe.top + safe.bottom).settled),
                          top: safe.top, bottom: safe.bottom)
        } action: { screen = $0 }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: isCovered)
    }
}

/// The player's subtitles: a view of its own, so a line that fades or moves redraws only itself.
private struct SubtitleLayer: View {
    let model: PlayerModel
    let scale: Double
    let bottomInset: CGFloat
    let topInset: CGFloat

    var body: some View {
        SubtitleOverlay(cues: model.activeCues, clock: model.subtitleClock, videoSize: model.videoSize,
                        fill: model.fillsScreen, scale: scale, bottomInset: bottomInset, topInset: topInset)
    }
}

/// The standard subtitle look (the Settings preview): a line as the player draws it.
struct SubtitleText: View {
    let text: String
    var scale: Double = 1

    var body: some View {
        SubtitleLineView(cue: WebVTT.Cue(start: 0, end: 1, text: text), pictureHeight: 320, scale: scale)
    }
}
