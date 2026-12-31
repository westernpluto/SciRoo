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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                PlayerArrangement(model: model, close: close)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        // A full-screen video player is the case Apple names for opting out of vertical bars.
        .toolbarVerticalBehavior(.disabled)
        .preferredColorScheme(.dark)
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
        dismiss()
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
        sessions.removeValue(forKey: request.session)?.model.teardown()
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
    @Environment(HistoryStore.self) private var history

    func body(content: Content) -> some View {
        content
            .environment(presenter)
            .fullScreenCover(item: $presenter.request) { request in
                PlayerScreen(request: request, history: history)
            }
    }
}

struct PlayerArrangement: View {
    let model: PlayerModel
    let close: () -> Void

    private var immersive: Bool { model.controlsOverlaid && !model.controlsVisible }

    var body: some View {
        ArrangementView {
            PlayerControlsView(model: model, close: close)
        } secondary: {
            VideoStageView(model: model)
        }
        .arrangementViewStyle(.overlay)
        .statusBarHidden(immersive)
        .persistentSystemOverlays(immersive ? .hidden : .automatic)
        .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
        .animation(.smooth, value: model.controlsOverlaid)
    }
}

/// The secondary view: the picture, subtitles and buffering state.
struct VideoStageView: View {
    let model: PlayerModel
    @AppStorage(Prefs.subtitleScale) private var subtitleScale = 1.0
    @State private var safeTop: CGFloat = 0
    @State private var width: CGFloat = 466

    /// What the player is doing, for VoiceOver (and the UI tests).
    private var status: String {
        switch model.phase {
        case .idle, .loading: "Loading"
        case .failed(let error): "Failed: \(error.localizedDescription)"
        case .playing: model.isBuffering ? "Buffering" : model.isPlaying ? "Playing" : "Paused"
        }
    }

    private var controlsCoverPicture: Bool { model.controlsOverlaid && model.controlsVisible }

    /// Subtitles move up while overlay controls cover the bottom of the picture.
    private var captionLift: CGFloat { controlsCoverPicture ? 96 : 14 }
    /// And down from the title and buttons over its top.
    private var captionDrop: CGFloat { controlsCoverPicture ? safeTop + PlayerTopBar.height(inWidth: width) + 4 : 0 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(model: model, fill: model.videoFill)
                .ignoresSafeArea()
                .accessibilityLabel("Video, \(model.anime.title), episode \(model.episode.number)")
                .accessibilityValue(status)
                .accessibilityIdentifier("player.video")
            // (with the controls over the picture, their play button shows it)
            if model.isBuffering || model.phase == .loading, !controlsCoverPicture {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }
            if controlsCoverPicture {
                // darker behind the controls, under the subtitles (they stay as bright as ever)
                LinearGradient(stops: [.init(color: .black.opacity(0.7), location: 0),
                                       .init(color: .clear, location: 0.28),
                                       .init(color: .clear, location: 0.62),
                                       .init(color: .black.opacity(0.8), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay {
            // on the picture, as the subtitles describe: an ASS file as SciRoo's ASS renderer draws it
            // (everything it says), WebVTT and SRT by the app's own overlay (see SubtitleOverlay)
            Group {
                if let ass = model.assRenderer {
                    // the file's own margins already keep dialogue off the edge: lifted only
                    // past controls over the picture
                    ASSSubtitleView(renderer: ass, videoSize: model.videoSize, fill: model.videoFill,
                                    visible: model.subtitlesEnabled, textScale: subtitleScale,
                                    bottomInset: max(captionLift - 14, 0),
                                    time: { [weak model] in model?.subtitleTime() ?? 0 })
                        .ignoresSafeArea()
                } else if !model.isPreparingASS {
                    SubtitleLayer(model: model, scale: subtitleScale, bottomInset: captionLift, topInset: captionDrop)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: captionLift)
        }
        .contentShape(.rect)
        .gesture(MagnifyGesture().onEnded { value in
            model.videoFill = value.magnification > 1
        })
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
                        fill: model.videoFill, scale: scale, bottomInset: bottomInset, topInset: topInset)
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
