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
            guard model == nil else { return }
            let newModel = PlayerModel(request: request, history: history)
            model = newModel
            newModel.start()
        }
        .onDisappear {
            model?.teardown()
        }
        .sheet(item: Binding(get: { model?.sourceNeedingCheck }, set: { model?.sourceNeedingCheck = $0 })) { source in
            // a source switched to in the player that Cloudflare wants checked: check, then switch
            CloudflareChallengeView(source: source) {
                model?.switchSource(to: source)
            }
        }
    }

    private func close() {
        model?.teardown()
        dismiss()
    }
}

private struct PlayerArrangement: View {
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

    /// What the player is doing, for VoiceOver (and the UI tests).
    private var status: String {
        switch model.phase {
        case .idle, .loading: "Loading"
        case .failed(let error): "Failed: \(error.localizedDescription)"
        case .playing: model.isBuffering ? "Buffering" : model.isPlaying ? "Playing" : "Paused"
        }
    }

    /// Subtitles move up while overlay controls cover the bottom of the picture.
    private var captionLift: CGFloat {
        model.controlsOverlaid && model.controlsVisible ? 96 : 14
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(model: model, fill: model.videoFill)
                .ignoresSafeArea()
                .accessibilityLabel("Video, \(model.anime.title), episode \(model.episode.number)")
                .accessibilityValue(status)
                .accessibilityIdentifier("player.video")
            if model.isBuffering || model.phase == .loading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }
        }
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
                } else {
                    SubtitleLayer(model: model, scale: subtitleScale, bottomInset: captionLift)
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

    var body: some View {
        SubtitleOverlay(cues: model.activeCues, clock: model.subtitleClock, videoSize: model.videoSize,
                        fill: model.videoFill, scale: scale, bottomInset: bottomInset)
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
