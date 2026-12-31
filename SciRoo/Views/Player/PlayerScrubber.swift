import AVFoundation
import Combine
import SwiftUI

/// The time line: what's played, what's loaded, where the opening and ending are, and, while
/// you drag, the picture there.
struct PlayerScrubber: View {
    let model: PlayerModel

    @State private var width: CGFloat = 1
    /// Where the video was when the drag began: dragging moves it from there, wherever on the
    /// line your finger is, so touching the line never jumps by accident. A tap goes there.
    @State private var origin: Double?
    /// Ends by itself if the system takes the touch away (a call, a notification pulled down).
    @GestureState private var isTouched = false

    private var isActive: Bool { model.isScrubbing }
    private var total: Double { max(model.duration, 1) }
    private func x(_ time: Double) -> CGFloat { width * min(max(time / total, 0), 1) }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.22))
                Rectangle().fill(.white.opacity(0.28)).frame(width: x(model.bufferedUntil))
                ForEach(model.skipIntervals, id: \.self) { interval in
                    Rectangle().fill(.yellow.opacity(0.55))
                        .frame(width: max(x(interval.end) - x(interval.start), 2))
                        .offset(x: x(interval.start))
                }
                Rectangle().fill(.tint).frame(width: x(model.displayTime))
            }
            .frame(height: isActive ? 10 : 5)
            .clipShape(.capsule)

            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .frame(width: isActive ? 22 : 14, height: isActive ? 22 : 14)
                .offset(x: x(model.displayTime) - (isActive ? 11 : 7))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .contentShape(.rect)
        .opacity(model.duration > 0 ? 1 : 0.4)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
        .overlay(alignment: .bottomLeading) {
            if isActive {
                ScrubBubble(model: model)
                    .offset(x: min(max(x(model.scrubTime) - ScrubBubble.size.width / 2, 0), max(width - ScrubBubble.size.width, 0)), y: -36)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
        }
        .gesture(drag, isEnabled: model.duration > 0)
        .onChange(of: isTouched) { _, touched in
            guard !touched else { return }
            origin = nil
            model.endScrub()
        }
        .animation(.snappy(duration: 0.2), value: isActive)
        .sensoryFeedback(.selection, trigger: isActive)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { model.displayTime }, set: { model.seek(to: $0) }), in: 0...total)
                .accessibilityLabel("Playback position")
                .accessibilityIdentifier("player.scrubber")
                .accessibilityValue("\(TimeFormat.string(model.displayTime)) of \(TimeFormat.string(model.duration))")
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouched) { _, touched, _ in touched = true }
            .onChanged { touch in
                if origin == nil { origin = model.currentTime }
                guard let origin else { return }
                if !model.isScrubbing {
                    guard abs(touch.translation.width) > 4 else { return }
                    model.beginScrub()
                }
                model.scrub(to: origin + touch.translation.width / width * total)
            }
            .onEnded { touch in
                if model.isScrubbing {
                    model.endScrub()
                } else if abs(touch.translation.height) < 20 {
                    model.seek(to: touch.location.x / width * total)
                    model.showControls()
                }
                origin = nil
            }
    }
}

/// The picture at the place you're dragging to, over its time.
private struct ScrubBubble: View {
    static let size = CGSize(width: 176, height: 99)
    let model: PlayerModel

    private var place: String? {
        model.skipIntervals.first { $0.contains(model.scrubTime) }.map {
            switch $0.slot {
            case 0: "Opening"
            case 1: "Ending"
            default: "Recap"
            }
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            // there from the start, unseen: a player with nowhere to show its picture never gets one
            PreviewSurface(player: model.preview.player)
                .frame(width: Self.size.width, height: Self.size.height)
                .background(.black)
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.35)) }
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .opacity(model.preview.isReady ? 1 : 0)
            Text([TimeFormat.string(model.scrubTime), place].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .glassEffect()
        }
        .frame(width: Self.size.width)
        .animation(.easeOut(duration: 0.15), value: model.preview.isReady)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PreviewSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {}
}

/// A second, silent player that never plays: it's moved to wherever the scrubber is, on the
/// stream's smallest picture, so you see where you're going while the episode stays put. It
/// loads only while you're dragging, and goes a little after.
@Observable
final class ScrubPreview {
    @ObservationIgnored let player: AVPlayer = {
        let player = AVPlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        return player
    }()
    /// There's a picture to show.
    private(set) var isReady = false

    @ObservationIgnored private var master: URL?
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var opening: AnyCancellable?
    @ObservationIgnored private var closing: Task<Void, Never>?

    func open(_ info: StreamInfo) {
        closing?.cancel()
        guard master != info.master else { return }
        close()
        master = info.master
        let item = AVPlayerItem(asset: PreparedAssets.make(info))
        item.preferredMaximumResolution = CGSize(width: 640, height: 360)
        item.preferredPeakBitRate = 800_000
        item.preferredForwardBufferDuration = 1
        opening = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in if status == .readyToPlay { self?.move() } }
        player.replaceCurrentItem(with: item)
    }

    func show(_ time: Double) {
        wanted = time
        move()
    }

    /// One move at a time, each to the latest place asked for: a fast drag skips the ones between.
    private func move() {
        guard !isMoving, let target = wanted, let item = player.currentItem, item.status == .readyToPlay else { return }
        wanted = nil
        isMoving = true
        let near = CMTime(seconds: 3, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: near, toleranceAfter: near) { [weak self] landed in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.isMoving = false
                if landed, !self.isReady { self.isReady = true }
                self.move()
            }
        }
    }

    /// Kept a little while, for the next drag.
    func rest() {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    func close() {
        closing?.cancel()
        opening = nil
        player.replaceCurrentItem(with: nil)
        master = nil
        wanted = nil
        isMoving = false
        isReady = false
    }
}
