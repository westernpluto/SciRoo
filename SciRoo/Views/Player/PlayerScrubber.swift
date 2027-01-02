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

/// The line itself: what's played and what's loaded; the opening, ending and recap in colour with
/// their names under them; and, while you drag, the picture there.
struct PlayerScrubber: View {
    let model: PlayerModel

    @State private var width: CGFloat = 1
    /// Where the video was when the drag began: dragging moves it from there, wherever on the
    /// line your finger is, so touching the line never jumps by accident. A tap goes there.
    @State private var origin: Double?
    /// Ends by itself if the system takes the touch away (a call, a notification pulled down).
    @GestureState private var isTouched = false

    #if os(macOS)
    /// A mouse needs less to hit; and the picture goes over the bar the line's in.
    private static let thin: CGFloat = 5, thick: CGFloat = 9, room: CGFloat = 22, lift: CGFloat = -74
    #else
    private static let thin: CGFloat = 8, thick: CGFloat = 14, room = PlayerMetrics.button, lift: CGFloat = -52
    #endif

    private var isActive: Bool { model.isScrubbing }
    /// The picture's up: for a drag, or (a Mac's pointer) for a look.
    private var showsPicture: Bool { isActive || model.peekTime != nil }
    private var total: Double { max(model.duration, 1) }
    private func x(_ time: Double) -> CGFloat { width * min(max(time / total, 0), 1) }

    var body: some View {
        let chapters = Chapter.all(model.skipIntervals, total: total, width: width)
        TrackLines(played: x(model.displayTime), loaded: x(model.bufferedUntil), chapters: chapters)
            .mask { TrackParts(breaks: chapters.flatMap { [$0.start, $0.end] }) }
            .frame(height: isTouched || showsPicture ? Self.thick : Self.thin)
            .clipShape(.capsule)
            .frame(maxWidth: .infinity)
            .frame(height: Self.room)
            #if os(iOS)
            .overlay(alignment: .topLeading) { ChapterNames(chapters: chapters) }
            #endif
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = max($0, 1) }
            // gliding between its four looks a second; right under your finger, and where a jump goes
            .animation(isActive ? nil : .linear(duration: 0.25), value: model.displayTime)
            .overlay(alignment: .bottomLeading) {
                // (always there, and only seen or not: its player needs a place to have its picture ready)
                let size = ScrubBubble.size(along: width)
                ScrubBubble(model: model, size: size)
                    .scaleEffect(showsPicture ? 1 : 0.9, anchor: .bottom)
                    .opacity(showsPicture ? 1 : 0)
                    .offset(x: min(max(x(isActive ? model.displayTime : model.peekTime ?? model.displayTime) - size.width / 2, -44), max(width + 44 - size.width, -44)), y: Self.lift)
            }
            .gesture(drag, isEnabled: model.duration > 0)
            #if os(macOS)
            .background {
                PointerWatch(isInPlayer: true) { point in
                    if let point, model.duration > 0 { model.peek(at: min(max(point.x / width, 0), 1) * total) } else { model.peek(at: nil) }
                }
            }
            .onDisappear { model.peek(at: nil) }
            #endif
            .onChange(of: isTouched) { _, touched in
                guard !touched else { return }
                origin = nil
                model.endScrub()
            }
            .animation(.spring(duration: 0.3, bounce: 0.2), value: showsPicture)
            .animation(.spring(duration: 0.3, bounce: 0.2), value: isTouched)
            .sensoryFeedback(.selection, trigger: isActive)
            .accessibilityRepresentation {
                Slider(value: Binding(get: { model.displayTime }, set: { model.seek(to: $0) }), in: 0...total)
                    .accessibilityLabel("Playback position")
                    .accessibilityIdentifier("player.scrubber")
                    .accessibilityValue("\(TimeFormat.string(model.displayTime)) of \(TimeFormat.string(model.duration))")
            }
    }

    #if os(macOS)
    /// A mouse is exact: the line goes where it's pressed, and along with it.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouched) { _, touched, _ in touched = true }
            .onChanged { mouse in
                if !model.isScrubbing { model.beginScrub() }
                model.scrub(to: mouse.location.x / width * total)
            }
            .onEnded { _ in model.endScrub() }
    }
    #else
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
    #endif
}

/// A part of the episode with a name, where it is on the line, and where its name goes.
nonisolated struct Chapter: Equatable, Sendable, Identifiable {
    let name: String
    let start: CGFloat
    let end: CGFloat
    /// The middle of its name (which can be wider than the part: there's room on either side).
    var label: CGFloat
    var id: CGFloat { start }

    static func name(_ interval: AniSkip.Interval) -> String {
        switch interval.slot {
        case 0: "Opening"
        case 1: "Ending"
        default: "Recap"
        }
    }

    /// About how wide a name is, at the size they're written.
    static func width(of name: String) -> CGFloat { CGFloat(name.count) * 5.7 }

    static func all(_ intervals: [AniSkip.Interval], total: Double, width: CGFloat) -> [Chapter] {
        guard total > 1, width > 1 else { return [] }
        var chapters: [Chapter] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            let start = width * min(max(interval.start / total, 0), 1), end = width * min(max(interval.end / total, 0), 1)
            guard end - start > 1 else { continue }
            var name = Self.name(interval), half = Self.width(of: name) / 2
            var middle = min(max((start + end) / 2, half), width - half)
            // clear of the one before: moved along a little, else shorter, else only its colour
            if let last = chapters.last, !last.name.isEmpty {
                let free = last.label + Self.width(of: last.name) / 2 + 6
                if middle - half < free {
                    if free + half * 2 <= max(end, middle + half) + 14, free + half * 2 <= width { middle = free + half } else { name = ""; half = 0 }
                }
            }
            chapters.append(Chapter(name: name, start: start, end: end, label: middle))
        }
        return chapters
    }
}

private struct ChapterNames: View {
    let chapters: [Chapter]

    var body: some View {
        ForEach(chapters) { chapter in
            Text(chapter.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tint)
                .brightness(0.12)
                .fixedSize()
                .position(x: chapter.label, y: PlayerMetrics.button - 7.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TrackLines: View {
    let played: CGFloat
    let loaded: CGFloat
    let chapters: [Chapter]

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(.white.opacity(0.24))
            Rectangle().fill(.white.opacity(0.26)).frame(width: loaded)
            Rectangle().fill(.white).frame(width: played)
            ForEach(chapters) { chapter in
                Rectangle().fill(.black).frame(width: chapter.end - chapter.start).offset(x: chapter.start) // (its colour as it is, over the white)
                Rectangle().fill(.tint.opacity(0.5)).frame(width: chapter.end - chapter.start).offset(x: chapter.start)
                Rectangle().fill(.tint).frame(width: min(max(played - chapter.start, 0), chapter.end - chapter.start)).offset(x: chapter.start)
            }
        }
    }
}

/// The line in parts: a hair's breadth open where the opening and ending begin and end.
nonisolated private struct TrackParts: Shape {
    let breaks: [CGFloat]

    func path(in rect: CGRect) -> Path {
        let gap: CGFloat = 3, round: CGFloat = 1.5
        // (none right at an end, where there'd be a sliver)
        let edges = breaks.filter { $0 > 8 && $0 < rect.width - 8 }.sorted()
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

/// The picture at the place you're dragging to, over its time and what's there. Until the first
/// one's in, the episode's colours stand in: there's always something above your finger.
private struct ScrubBubble: View {
    let model: PlayerModel
    let size: CGSize

    /// Bigger where there's room.
    static func size(along width: CGFloat) -> CGSize { width > 560 ? CGSize(width: 272, height: 153) : CGSize(width: 208, height: 117) }

    var body: some View {
        VStack(spacing: 8) {
            // there from the start, unseen: a player with nowhere to show its picture never gets one
            PreviewSurface(player: model.preview.player)
                .overlay {
                    if !model.preview.isReady {
                        SoftImage(url: model.episode.thumbnail ?? model.anime.poster)
                            .overlay { Color.black.opacity(0.35) }
                            .overlay { ProgressView().tint(.white) }
                            .transition(.opacity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .background(.black)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1.5) }
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black).shadow(color: .black.opacity(0.5), radius: 14, y: 6) }
            HStack(spacing: 6) {
                let time = model.isScrubbing ? model.scrubTime : model.peekTime ?? model.scrubTime
                if let here = model.skipIntervals.first(where: { $0.contains(time) }) { Text(Chapter.name(here)).foregroundStyle(.tint).brightness(0.12) }
                Text(TimeFormat.string(time)).monospacedDigit().foregroundStyle(.white)
            }
            .font(.callout.weight(.bold))
            .shadow(color: .black.opacity(0.7), radius: 5)
        }
        .frame(width: size.width)
        .animation(.easeOut(duration: 0.15), value: model.preview.isReady)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PreviewSurface {
    let player: AVPlayer

    private func makeView() -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }
}

#if os(macOS)
extension PreviewSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> PlayerLayerView { makeView() }
    func updateNSView(_ view: PlayerLayerView, context: Context) {}
}
#else
extension PreviewSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerLayerView { makeView() }
    func updateUIView(_ view: PlayerLayerView, context: Context) {}
}
#endif

/// A second, silent player that never plays: it's moved to wherever the scrubber is, on the
/// stream's smallest picture, so you see where you're going while the episode stays put. It's made
/// ready as the controls come up (its first picture takes a second or more to fetch, about as long
/// as a drag), and goes a while after they do.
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
    @ObservationIgnored private var exactly = false
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var opening: AnyCancellable?
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// `at`: where to have a picture ready.
    func open(_ info: StreamInfo, at time: Double? = nil) {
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
        wanted = time
        player.replaceCurrentItem(with: item)
    }

    func show(_ time: Double) {
        wanted = time
        exactly = false
        move()
        // the finger rests: the very picture it'll go on from, not one near it
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.18))
            guard let self, !Task.isCancelled else { return }
            self.wanted = time
            self.exactly = true
            self.move()
        }
    }

    /// One move at a time, each to the latest place asked for: a fast drag skips the ones between.
    private func move() {
        guard !isMoving, let target = wanted, let item = player.currentItem, item.status == .readyToPlay else { return }
        wanted = nil
        isMoving = true
        let near = exactly ? CMTime.zero : CMTime(seconds: 3, preferredTimescale: 600)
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
        guard master != nil else { return }
        settling?.cancel()
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    func close() {
        closing?.cancel()
        settling?.cancel()
        opening = nil
        player.replaceCurrentItem(with: nil)
        master = nil
        wanted = nil
        isMoving = false
        isReady = false
    }
}
