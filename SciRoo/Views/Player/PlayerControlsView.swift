import SwiftUI

/// Sizes and spacing the player's controls share: those of Apple's own player on iOS 27, which
/// people's hands and eyes already know.
enum PlayerMetrics {
    /// From the edges of the screen.
    static let margin: CGFloat = 24
    /// Every button but the ones in the middle, and the time line.
    static let button: CGFloat = 44
    /// Between things that belong together.
    static let gap: CGFloat = 12
}

/// The primary view of the player's overlay arrangement.
/// Reads `overlayArrangementZIndex`: non-zero while layered over the video (flat display),
/// zero once the arrangement has split the views apart (partially folded iPhone Duo).
struct PlayerControlsView: View {
    let model: PlayerModel
    let close: () -> Void
    @Environment(\.overlayArrangementZIndex) private var zIndex

    var body: some View {
        Group {
            if zIndex != 0 {
                OverlayControls(model: model, close: close)
            } else {
                PanelControls(model: model, close: close)
            }
        }
        .overlay {
            // iOS hands the touch that closes a menu on to what's under it: here it goes no further
            if model.isMenuUp { Color.clear.contentShape(.rect).onTapGesture { model.menusClosed() }.ignoresSafeArea().accessibilityHidden(true) }
        }
        .onChange(of: zIndex, initial: true) { _, newValue in
            model.setControlsOverlaid(newValue != 0)
        }
    }
}

// MARK: - Flat display: controls over the picture

/// Each part is a view of its own that reads only what it shows: the time moving on four times a
/// second redraws the time line and nothing else.
private struct OverlayControls: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var frame = ScreenFrame()
    /// Where the buttons along the top go (kept here: they come and go).
    @State private var bar = EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24)
    /// The same with the clock hidden.
    @State private var barAlone: EdgeInsets?

    private var isShown: Bool { model.controlsVisible && !model.isLocked }
    private var isThere: Bool { isShown || model.controlsLinger }

    var body: some View {
        ZStack {
            PictureTouches(model: model)
            EpisodesOverlay(model: model, safe: frame.safe)
            ZStack {
                if isThere, !model.isFailed {
                    CenterControls(model: model, screen: frame.size)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    BottomControls(model: model, insets: frame.insets)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if isThere || (model.isFailed && !model.showsEpisodes) {
                    TopControls(model: model, insets: bar, close: close)
                        .transition(.opacity.combined(with: .offset(y: -8)))
                }
                ContextualActions(model: model, frame: frame, isRaised: isThere)
            }
            .modifier(MakesWayForEpisodes(model: model))
            PlayerMessages(model: model, top: frame.insets.top, isLowered: isShown)
            if model.isLocked { UnlockPrompt(model: model, insets: frame.insets) }
            PlayerFailure(model: model)
        }
        // the whole screen, once and for all of them: each part doing it for itself was laid out
        // afresh as it left, and drifted as it faded
        .background { TopBarRegion(alone: { barAlone = $0 }) { bar = $0 }.allowsHitTesting(false) } // (it's the whole screen's size)
        .ignoresSafeArea()
        .background { Color.clear.onGeometryChange(for: ScreenFrame.self) { ScreenFrame($0) } action: { frame = $0 } }
        .onChange(of: EpisodesLayout.make(screen: frame.size, safe: frame.safe, bar: barAlone ?? bar, video: model.videoSize), initial: true) { _, layout in
            model.episodesLayout = layout
        }
        .onChange(of: frame.size) { model.dropEpisodeList() }
        .onDisappear { model.isLocked = false } // folded: the panel has no lock
    }
}

/// Out of the list's way at once, all of it together: each piece of glass blurs what moves behind
/// it, every frame.
private struct MakesWayForEpisodes: ViewModifier {
    let model: PlayerModel

    func body(content: Content) -> some View {
        let isAside = model.showsEpisodes || model.controlsLinger
        content
            .transaction(value: model.controlsLinger) { if !model.controlsVisible { $0.animation = nil } } // (gone once they aren't seen)
            .opacity(isAside ? 0 : 1)
            .animation(.easeOut(duration: 0.14), value: isAside)
            .allowsHitTesting(!isAside)
        // (nothing for VoiceOver: what isn't seen isn't read, and said here it was taken for the one
        // button there may be, Skip Opening, which then lay over the whole screen and every other)
    }
}

/// The whole screen, and how far in from its edges things go.
nonisolated struct ScreenFrame: Equatable, Sendable {
    var size = CGSize(width: 466, height: 678)
    var insets = EdgeInsets(top: 24, leading: 24, bottom: 40, trailing: 24)
    /// What the system keeps for itself along the edges.
    var safe = EdgeInsets()

    init() {}

    init(_ proxy: GeometryProxy) {
        safe = proxy.settledSafeArea
        let inside = proxy.settledSize
        size = CGSize(width: (inside.width + safe.leading + safe.trailing).settled, height: (inside.height + safe.top + safe.bottom).settled)
        insets = EdgeInsets(top: max(safe.top + 8, 24), leading: safe.leading > 0 ? safe.leading + 8 : 24,
                            bottom: safe.bottom > 0 ? safe.bottom + 6 : 24, trailing: safe.trailing > 0 ? safe.trailing + 8 : 24)
    }
}

/// Close, then AirPlay and Picture in Picture together, level with the clock where it leaves room.
private struct TopControls: View {
    let model: PlayerModel
    let insets: EdgeInsets
    let close: () -> Void

    var body: some View {
        HStack(spacing: PlayerMetrics.gap) {
            CloseButton(close: close)
            ScreenButtons(model: model)
            Spacer(minLength: 0)
        }
        .opacity(model.isScrubbing ? 0 : 1)
        .padding(insets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.15), value: model.isScrubbing)
    }
}

/// Where iOS would put a bar along the top: beside the clock and the camera when they're off to
/// one side (iPhone Duo), under them when they're in the middle. With the clock hidden there may
/// be more room: that's `alone`.
private struct TopBarRegion: UIViewRepresentable {
    var alone: @MainActor (EdgeInsets) -> Void = { _ in }
    let onChange: @MainActor (EdgeInsets) -> Void

    func makeUIView(context: Context) -> Reader {
        let view = Reader()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Reader, context: Context) {
        view.onChange = onChange
        view.alone = alone
    }

    final class Reader: UIView {
        var onChange: (@MainActor (EdgeInsets) -> Void)?
        var alone: (@MainActor (EdgeInsets) -> Void)?
        private var last: EdgeInsets?
        private var lastAlone: EdgeInsets?

        override func layoutSubviews() {
            super.layoutSubviews()
            let region = edgeInsets(for: .bar(onEdge: UIRectEdge.top, extent: PlayerMetrics.button))
            let insets = EdgeInsets(top: max(region.top, 20), leading: max(region.left, PlayerMetrics.margin), bottom: 0,
                                    trailing: max(region.right, PlayerMetrics.margin)).settled
            // the clock hides along with the controls, and without it the place is another: they'd
            // jump there on their way out
            let isAlone = window?.windowScene?.statusBarManager?.isStatusBarHidden == true
            if isAlone, insets != lastAlone {
                lastAlone = insets
                Task { self.alone?(insets) } // (not while laying out)
            }
            guard !isAlone || measured != bounds.size, insets != last else {
                if !isAlone { measured = bounds.size }
                return
            }
            if !isAlone { measured = bounds.size }
            last = insets
            Task { self.onChange?(insets) }
        }

        /// The size it was measured at with the clock showing.
        private var measured: CGSize?
    }
}

/// The title, the menus, and the time line under them.
private struct BottomControls: View {
    let model: PlayerModel
    let insets: EdgeInsets

    var body: some View {
        VStack(spacing: PlayerMetrics.gap) {
            HStack(alignment: .bottom, spacing: PlayerMetrics.gap) {
                PlayerTitle(model: model)
                PlayerTools(model: model)
            }
            .opacity(model.isScrubbing ? 0 : 1)
            PlayerTimeBar(model: model)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { model.coveredBottom = $0 + insets.bottom }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.bottom, insets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeInOut(duration: 0.15), value: model.isScrubbing)
    }
}

/// Play in the exact middle of the picture, with ten seconds and an episode either way.
private struct CenterControls: View {
    let model: PlayerModel
    let screen: CGSize

    var body: some View {
        // (a phone on its side has a line of subtitles to fit between these and the title)
        TransportControls(model: model, size: screen.height < 480 ? .low : screen.width >= 600 ? .large : .regular)
            .opacity(model.isScrubbing ? 0 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.15), value: model.isScrubbing)
    }
}

/// Skip Opening, or the next episode: at the bottom, and above the controls when they're up.
private struct ContextualActions: View {
    let model: PlayerModel
    let frame: ScreenFrame
    let isRaised: Bool

    /// A phone on its side: the card goes to the top, clear of the buttons in the middle.
    private var goesOnTop: Bool { isRaised && frame.size.height < 480 && model.upNext != nil }

    var body: some View {
        let hasRoom = !(model.isScrubbing || model.isLocked || model.isFailed || (model.showsEpisodes && !model.controlsLinger) || model.episodesAreLeaving)
        Group {
            if hasRoom, let next = model.upNext {
                UpNextCard(model: model, episode: next)
            } else if hasRoom, let skip = model.activeSkip {
                SkipButton(label: skip.label) { model.performSkip() }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottomTrailing)))
        .padding(.trailing, frame.insets.trailing)
        .padding(.top, frame.insets.top)
        .padding(.bottom, isRaised ? model.coveredBottom + PlayerMetrics.gap : frame.insets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: goesOnTop ? .topTrailing : .bottomTrailing)
        .animation(.smooth(duration: 0.35), value: model.activeSkip)
        .animation(.smooth(duration: 0.35), value: model.showsUpNext)
    }
}

/// A word on what just happened, or that it's playing at twice the speed.
private struct PlayerMessages: View {
    let model: PlayerModel
    let top: CGFloat
    /// Under the buttons along the top.
    let isLowered: Bool

    var body: some View {
        VStack {
            if model.isFast {
                Label("2×", systemImage: "forward.fill").modifier(MessageStyle())
            } else if let toast = model.toast {
                Text(toast).modifier(MessageStyle())
            }
            Spacer(minLength: 0)
        }
        .padding(.top, top + (isLowered ? PlayerMetrics.button + PlayerMetrics.gap : 0))
        .padding(.horizontal, PlayerMetrics.margin)
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.3), value: model.toast)
        .animation(.smooth(duration: 0.2), value: model.isFast)
    }
}

struct MessageStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(in: .capsule)
            .transition(.opacity.combined(with: .scale(scale: 0.9)).combined(with: .offset(y: -8)))
    }
}

private struct UnlockPrompt: View {
    let model: PlayerModel
    let insets: EdgeInsets

    var body: some View {
        Group {
            if model.showsUnlock {
                Button { model.unlock() } label: {
                    Label("Unlock", systemImage: "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .frame(height: PlayerMetrics.button)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityIdentifier("player.unlock")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.bottom, insets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.smooth(duration: 0.25), value: model.showsUnlock)
    }
}

private struct PlayerFailure: View {
    let model: PlayerModel

    var body: some View {
        if case .failed(let error) = model.phase, !model.showsEpisodes {
            PlayerErrorCard(model: model, error: error)
                .padding(PlayerMetrics.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }
}

// MARK: Touching the picture

/// Tap toggles the controls; double-tap a side skips ten seconds, and each tap after it ten
/// more; hold for twice the speed; pinch to fill the screen.
private struct PictureTouches: View {
    let model: PlayerModel
    @State private var burst: SeekBurst?
    @GestureState private var isHeld = false

    var body: some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            ZStack {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                        guard !model.isLocked else { return model.promptUnlock() }
                        skip(forward: location.x >= half, times: burst == nil ? 1 : 2)
                    }
                    .onTapGesture(coordinateSpace: .local) { location in
                        if model.isLocked {
                            model.promptUnlock()
                        } else if let burst, burst.isForward == (location.x >= half) {
                            skip(forward: burst.isForward, times: 1)
                        } else {
                            model.toggleControls()
                        }
                    }
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.4)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .updating($isHeld) { value, held, _ in
                                if case .second(true, _) = value { held = true }
                            }, isEnabled: !model.isLocked)
                    .simultaneousGesture(MagnifyGesture().onEnded { value in
                        withAnimation(.smooth) { model.videoFill = value.magnification > 1 }
                    }, isEnabled: !model.isLocked)
                if let burst {
                    // on the picture itself, not the black above and below it
                    let picture = SubtitleOverlay.pictureRect(video: model.videoSize, in: proxy.size, fill: model.videoFill)
                        .intersection(CGRect(origin: .zero, size: proxy.size))
                    SeekBurstView(burst: burst, width: picture.width * 0.4)
                        .frame(width: picture.width, height: picture.height, alignment: burst.isForward ? .trailing : .leading)
                        .clipped()
                        .position(x: picture.midX, y: picture.midY)
                        .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: burst == nil)
        .task(id: burst) {
            guard burst != nil else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { burst = nil }
        }
        .onChange(of: isHeld) { _, held in
            if held { model.beginFast() } else { model.endFast() }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.isFast) { _, fast in fast }
        .accessibilityAction(named: "Show Controls") { model.showControls() }
    }

    private func skip(forward: Bool, times: Int) {
        let seconds = 10 * times
        model.hideControls() // the seconds show where they were
        withAnimation(.snappy(duration: 0.2)) {
            if let going = burst, going.isForward == forward {
                burst = SeekBurst(isForward: forward, seconds: going.seconds + seconds)
            } else {
                burst = SeekBurst(isForward: forward, seconds: seconds)
            }
        }
        model.skip(by: Double(forward ? seconds : -seconds), quietly: true)
    }
}

// MARK: - Folded: a dedicated control panel

/// Beside the video (book pose) or below it (laptop pose): the same pieces, laid out down the
/// panel, then the episodes.
private struct PanelControls: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var bar = EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24)

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width > proxy.size.height * 1.3
            VStack(alignment: .leading, spacing: isWide ? 14 : 20) {
                HStack(spacing: PlayerMetrics.gap) {
                    CloseButton(close: close)
                    ScreenButtons(model: model)
                }
                HStack(alignment: .bottom, spacing: PlayerMetrics.gap) {
                    PlayerTitle(model: model)
                    PlayerTools(model: model)
                }
                PlayerTimeBar(model: model)
                    .zIndex(1) // its picture goes over what's above
                TransportControls(model: model, size: .regular)
                    .frame(maxWidth: .infinity)
                PanelNotices(model: model)
                PanelEpisodes(model: model, isWide: isWide)
            }
            .padding(.horizontal, PlayerMetrics.margin)
            .padding(.top, bar.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea()
        .background { TopBarRegion { bar = $0 }.allowsHitTesting(false).ignoresSafeArea() }
        .background { EpisodeGlow(model: model, isBeside: true).ignoresSafeArea() }
    }
}

private struct PanelNotices: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: PlayerMetrics.gap) {
            if case .failed(let error) = model.phase {
                PlayerErrorCard(model: model, error: error)
            } else if let next = model.upNext {
                UpNextCard(model: model, episode: next)
            } else if let skip = model.activeSkip {
                SkipButton(label: skip.label) { model.performSkip() }
            }
            if let toast = model.toast { Text(toast).modifier(MessageStyle()) }
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth, value: model.activeSkip)
        .animation(.smooth, value: model.showsUpNext)
        .animation(.smooth, value: model.toast)
    }
}

private struct PanelEpisodes: View {
    let model: PlayerModel
    let isWide: Bool
    @State private var jump: Int?

    var body: some View {
        if model.episodes.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: PlayerMetrics.gap) {
                    Text("Episodes").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    EpisodeJump(stops: EpisodeJump.stops(model.episodes)) { jump = $0 }
                }
                .padding(.horizontal, PlayerMetrics.margin)
                EpisodeList(model: model, axis: isWide ? .horizontal : .vertical, margin: PlayerMetrics.margin, bottom: 40, jump: $jump) { if $0 != model.index { model.play(at: $0) } }
            }
            .padding(.horizontal, -PlayerMetrics.margin) // (it has its own)
        }
    }
}

// MARK: - The pieces

struct CloseButton: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            Label("Close", systemImage: "xmark")
                .labelStyle(ToolLabelStyle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("player.close")
    }
}

/// AirPlay and Picture in Picture: where the picture goes.
private struct ScreenButtons: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 0) {
            AirPlayButton(model: model)
            if model.canUsePictureInPicture {
                Button { model.togglePictureInPicture() } label: {
                    Label("Picture in Picture", systemImage: model.isPictureInPictureActive ? "pip.exit" : "pip.enter")
                }
            }
        }
        .labelStyle(ToolLabelStyle())
        .buttonStyle(ToolButtonStyle())
        .glassEffect(in: .capsule)
    }
}

/// The episodes, the subtitles, and everything else.
private struct PlayerTools: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 0) {
            if model.episodes.count > 1, model.controlsOverlaid { // (the folded panel lists them)
                Button { model.openEpisodes() } label: { Label("Episodes", systemImage: "rectangle.stack") }
                    .labelStyle(ToolLabelStyle())
                    .buttonStyle(ToolButtonStyle())
                    .accessibilityIdentifier("player.episodes.open")
            }
            PlayerMenuButton(title: "Subtitles", symbol: model.subtitlesEnabled && model.hasSubtitles ? "captions.bubble.fill" : "captions.bubble",
                             isEnabled: model.hasSubtitles, content: { PlayerMenus.subtitles(model) }, onOpen: { model.menuOpened($0) })
            PlayerMenuButton(title: "Playback Options", symbol: "ellipsis",
                             content: { PlayerMenus.options(model) }, onOpen: { model.menuOpened($0) })
        }
        .padding(.horizontal, 2)
        .glassEffect(in: .capsule)
    }
}

/// An icon the size of the player's buttons.
struct ToolLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration) // (both parts, so it keeps its name for VoiceOver)
            .labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: PlayerMetrics.button, height: PlayerMetrics.button)
            .contentShape(.rect)
    }
}

/// A button on glass it shares: only its icon gives under the finger.
struct ToolButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.2), value: configuration.isPressed)
    }
}

/// The episode, under the show's name.
private struct PlayerTitle: View {
    let model: PlayerModel

    var body: some View {
        let episode = model.episode, name = model.anime.title
        let dub = model.mode == .dub ? "Dub" : nil
        VStack(alignment: .leading, spacing: 2) {
            Text((episode.title == nil ? [name, dub] : ["Episode \(episode.number)", dub, name]).compactMap { $0 }.joined(separator: " · "))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(episode.title ?? "Episode \(episode.number)")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.85)
        }
        .lineLimit(1)
        .shadow(color: .black.opacity(0.35), radius: 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct TransportControls: View {
    /// The buttons' sizes and the room between them.
    struct Size {
        let play: CGFloat, skip: CGFloat, step: CGFloat, gap: CGFloat
        static let regular = Size(play: 84, skip: 58, step: 44, gap: 18)
        static let large = Size(play: 92, skip: 64, step: 50, gap: 38)
        static let low = Size(play: 72, skip: 52, step: 44, gap: 38)
    }

    let model: PlayerModel
    let size: Size

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: size.gap) {
                RoundButton(title: "Previous Episode", symbol: "backward.end.fill", size: size.step) { model.previous() }
                    .disabled(!model.hasPrevious)
                RoundButton(title: "Back 10 Seconds", symbol: "gobackward.10", size: size.skip, turns: .counterClockwise) { model.skip(by: -10) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                PlayButton(model: model, size: size.play)
                RoundButton(title: "Forward 10 Seconds", symbol: "goforward.10", size: size.skip, turns: .clockwise) { model.skip(by: 10) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                RoundButton(title: "Next Episode", symbol: "forward.end.fill", size: size.step) { model.next() }
                    .disabled(!model.hasNext)
            }
        }
    }
}

private struct PlayButton: View {
    let model: PlayerModel
    let size: CGFloat

    private var isWaiting: Bool { model.isBuffering || model.phase == .loading }
    /// While an episode's on its way it's going to play: no flash of the other icon.
    private var showsPause: Bool { model.isPlaying || model.phase == .loading }

    var body: some View {
        Button { model.togglePlay() } label: {
            Label(showsPause ? "Pause" : "Play", systemImage: showsPause ? "pause.fill" : "play.fill")
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.42, weight: .semibold))
                .contentTransition(.symbolEffect(.replace.downUp))
                .modifier(WaitsVisibly(isWaiting: isWaiting))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(.circle)
                .glassEffect(.clear.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .disabled(model.phase == .loading)
        .keyboardShortcut(.space, modifiers: [])
    }
}

/// A spinner in something's place, once it's clear there's a wait: a skip that lands at once
/// doesn't flash one.
struct WaitsVisibly: ViewModifier {
    let isWaiting: Bool
    @State private var shows = false

    func body(content: Content) -> some View {
        content
            .opacity(shows ? 0 : 1)
            .overlay { if shows { ProgressView().controlSize(.large).tint(.white).transition(.opacity) } }
            .animation(.easeInOut(duration: 0.2), value: shows)
            .task(id: isWaiting) {
                guard isWaiting else { return shows = false }
                try? await Task.sleep(for: .seconds(0.6))
                if !Task.isCancelled { shows = true }
            }
    }
}

private struct RoundButton: View {
    enum Turn { case clockwise, counterClockwise }

    let title: String
    let symbol: String
    let size: CGFloat
    var turns: Turn?
    let action: () -> Void
    @State private var presses = 0
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            presses += 1
            action()
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: size * (turns == nil ? 0.4 : 0.46), weight: .medium))
                .symbolEffect(.rotate.byLayer, options: .speed(2).nonRepeating, value: turns == .clockwise ? presses : 0)
                .symbolEffect(.rotate.counterClockwise.byLayer, options: .speed(2).nonRepeating, value: turns == .counterClockwise ? presses : 0)
                .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.35))
                .frame(width: size, height: size)
                .contentShape(.circle)
                .glassEffect(.clear.interactive(isEnabled), in: .circle)
        }
        .buttonStyle(.plain)
    }
}

struct SkipButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: "forward.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: PlayerMetrics.button)
                .contentShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("player.skip")
    }
}

/// It didn't play: why, and what to do about it.
private struct PlayerErrorCard: View {
    let model: PlayerModel
    let error: ProviderError
    @State private var showsChallenge = false

    private var otherMode: AudioMode? {
        if case .noSources(let mode) = error { mode.toggled } else { nil }
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: error == .cloudflare ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.bottom, 4)
                Text(error == .cloudflare ? "One Quick Check" : "This Episode Didn’t Play")
                    .font(.headline)
                Text(error.localizedDescription)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                if error == .cloudflare {
                    action("Verify", isMain: true) { showsChallenge = true }
                } else if let otherMode {
                    action("Watch the \(otherMode.label)", isMain: true) { model.switchMode(to: otherMode) }
                } else {
                    action("Try Again", isMain: true) { model.retry() }
                }
                Menu {
                    ForEach(model.sourceChoices.filter { $0 != model.currentSource }) { source in
                        Button(source.name) { model.switchSource(to: source) }
                    }
                } label: {
                    Text("Another Source").errorAction(isMain: false)
                }
                if error == .cloudflare || otherMode != nil { action("Try Again", isMain: false) { model.retry() } }
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: 340)
        .glassEffect(in: .rect(cornerRadius: 32))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.error")
        .sheet(isPresented: $showsChallenge) {
            CloudflareChallengeView(source: model.currentSource, onSolved: {})
        }
        .task(id: error) {
            if error == .cloudflare, ChallengeThrottle.claim(model.currentSource) { showsChallenge = true }
        }
        .onChange(of: ChallengeCenter.shared.solved) { _, _ in model.retry() }
    }

    private func action(_ title: String, isMain: Bool, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(title).errorAction(isMain: isMain) }
            .buttonStyle(PressedStyle())
    }
}

private extension View {
    func errorAction(isMain: Bool) -> some View {
        font(.body.weight(.semibold))
            .foregroundStyle(isMain ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(isMain ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.16)), in: .capsule)
            .contentShape(.capsule)
    }
}
