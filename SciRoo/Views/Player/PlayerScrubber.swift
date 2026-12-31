import AVFoundation
import Combine
import SwiftUI

/// The time line in its glass: how far you are, the line, and what's left.
struct PlayerTimeBar: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            TimeLabel(model: model, isRemaining: false)
            PlayerScrubber(model: model)
            TimeLabel(model: model, isRemaining: true)
        }
        .padding(.horizontal, 16)
        .frame(height: PlayerMetrics.button)
        .glassEffect(in: .capsule)
        .opacity(model.isFailed ? 0.5 : 1)
        .allowsHitTesting(!model.isFailed)
    }
}

/// As wide as the longest time it'll show, so the line beside it never moves.
private struct TimeLabel: View {
    let model: PlayerModel
    let isRemaining: Bool

    private var text: String {
        guard model.duration > 0 else { return isRemaining ? "−-:--" : TimeFormat.string(model.displayTime) }
        return isRemaining ? "−" + TimeFormat.string(max(model.duration - model.displayTime, 0)) : TimeFormat.string(model.displayTime)
    }

    var body: some View {
        Text((isRemaining ? "−" : "") + TimeFormat.string(model.duration))
            .hidden()
            .overlay(alignment: isRemaining ? .trailing : .leading) { Text(text).fixedSize() }
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
            .accessibilityHidden(true)
    }
}

/// The line itself: what's played, what's loaded, a break where the opening and ending start
/// and stop, and, while you drag, the picture there.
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
        TrackLines(played: x(model.displayTime), loaded: x(model.bufferedUntil))
            .mask { TrackParts(breaks: model.skipIntervals.flatMap { [$0.start / total, $0.end / total] }) }
            .frame(height: isTouched || isActive ? 14 : 8)
            .clipShape(.capsule)
            .frame(maxWidth: .infinity)
            .frame(height: PlayerMetrics.button)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = max($0, 1) }
            // gliding between its four looks a second; right under your finger, and where a jump goes
            .animation(isActive ? nil : .linear(duration: 0.25), value: model.displayTime)
            .overlay(alignment: .bottomLeading) {
                if isActive {
                    ScrubBubble(model: model)
                        .offset(x: min(max(x(model.scrubTime) - ScrubBubble.size.width / 2, -44), max(width + 44 - ScrubBubble.size.width, -44)), y: -52)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
            .gesture(drag, isEnabled: model.duration > 0)
            .onChange(of: isTouched) { _, touched in
                guard !touched else { return }
                origin = nil
                model.endScrub()
            }
            .animation(.spring(duration: 0.3, bounce: 0.2), value: isActive)
            .animation(.spring(duration: 0.3, bounce: 0.2), value: isTouched)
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

private struct TrackLines: View {
    let played: CGFloat
    let loaded: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(.white.opacity(0.24))
            Rectangle().fill(.white.opacity(0.26)).frame(width: loaded)
            Rectangle().fill(.white).frame(width: played)
        }
    }
}

/// The line in parts: a hair's breadth open where the opening and ending begin and end.
nonisolated private struct TrackParts: Shape {
    let breaks: [Double]

    func path(in rect: CGRect) -> Path {
        let gap: CGFloat = 3, round: CGFloat = 1.5
        // (none right at an end, where there'd be a sliver)
        let edges = breaks.map { rect.width * $0 }.filter { $0 > 8 && $0 < rect.width - 8 }.sorted()
        var path = Path(), start: CGFloat = 0
        for edge in edges + [rect.width + gap / 2] {
            let end = edge - gap / 2
            if end > start {
                path.addRoundedRect(in: CGRect(x: start, y: 0, width: end - start, height: rect.height), cornerSize: CGSize(width: round, height: round))
            }
            start = edge + gap / 2
        }
        return path
    }
}

/// The picture at the place you're dragging to, over its time.
private struct ScrubBubble: View {
    static let size = CGSize(width: 192, height: 108)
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
        VStack(spacing: 8) {
            // there from the start, unseen: a player with nowhere to show its picture never gets one
            PreviewSurface(player: model.preview.player)
                .frame(width: Self.size.width, height: Self.size.height)
                .background(.black)
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.25)) }
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                .opacity(model.preview.isReady ? 1 : 0)
            HStack(spacing: 6) {
                if let place { Text(place).foregroundStyle(.white.opacity(0.75)) }
                Text(TimeFormat.string(model.scrubTime)).monospacedDigit()
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 5)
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
