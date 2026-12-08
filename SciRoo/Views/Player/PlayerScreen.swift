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
        .overlay(alignment: .bottom) {
            if let caption = model.caption {
                SubtitleText(text: caption, scale: subtitleScale)
                    .padding(.horizontal, 28)
                    .padding(.bottom, captionLift)
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.2), value: captionLift)
            }
        }
        .contentShape(.rect)
        .gesture(MagnifyGesture().onEnded { value in
            model.videoFill = value.magnification > 1
        })
    }
}

/// Subtitle styling shared by the player and the Settings preview.
struct SubtitleText: View {
    let text: String
    var scale: Double = 1
    @ScaledMetric(relativeTo: .title3) private var baseSize: CGFloat = 19

    var body: some View {
        Text(text)
            .font(.system(size: baseSize * scale, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.9), radius: 1.5, x: 0, y: 1)
            .shadow(color: .black.opacity(0.6), radius: 6)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.35), in: .rect(cornerRadius: 6))
    }
}
