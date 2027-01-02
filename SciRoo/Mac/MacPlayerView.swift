#if os(macOS)
import SwiftUI

/// The Mac's player. The picture has the window; its name and the way back are along the top, and
/// everything that plays it is in one bar that floats at its foot, as Mac players have it: the
/// volume to one side, playing in the middle, the rest to the other, and the time line under them.
/// The episodes open down the side, and the picture makes room.
struct MacPlayerView: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                VideoStageView(model: model)
                PictureClicks(model: model)
                Chrome(model: model, close: close)
            }
            .clipped()
            if model.showsSidebar {
                EpisodeSidebar(model: model)
                    .frame(width: 348)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .modifier(PointerAndWindow(model: model, close: close))
        .animation(.smooth(duration: 0.32), value: model.showsSidebar)
        .environment(\.isInPlayer, true)
        .onAppear { model.setControlsOverlaid(true) }
    }
}

/// What's over the picture.
private struct Chrome: View {
    let model: PlayerModel
    let close: () -> Void
    /// From the foot of the window to the top of the bar.
    @State private var barTop: CGFloat = 110

    var body: some View {
        let isShown = model.controlsVisible || model.isFailed
        ZStack {
            PlayPulse(model: model)
            VStack(spacing: 0) {
                if isShown { TitleBar(model: model, close: close).transition(.opacity.combined(with: .offset(y: -6))) }
                Spacer(minLength: 0)
                if model.controlsVisible, !model.isFailed {
                    ControlBar(model: model)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 22)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { height in
                            barTop = height
                            model.coveredBottom = height + 12 // (a line of subtitles just over it)
                        }
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            Offers(model: model, bottom: model.controlsVisible ? barTop + 14 : 28)
            PlayerMessages(model: model, top: 18, isLowered: isShown)
            if case .failed(let error) = model.phase {
                PlayerErrorCard(model: model, error: error).transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.2), value: isShown)
        .animation(.easeInOut(duration: 0.2), value: model.isFailed)
    }
}

// MARK: - Along the top

/// Back, what's playing, and its episodes: in the window's own bar, beside its three buttons.
private struct TitleBar: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var isFull = PlayerWindow.isFullScreen

    var body: some View {
        let episode = model.episode
        HStack(spacing: 12) {
            Button(action: close) { Label("Back", systemImage: "chevron.left").font(.system(size: 14, weight: .semibold)) }
                .buttonStyle(IconButtonStyle())
                .help("Back (Esc)")
            VStack(alignment: .leading, spacing: 1) {
                Text(episode.title ?? "Episode \(episode.number)").font(.system(size: 14, weight: .semibold))
                Text([model.anime.title, episode.title == nil ? nil : "Episode \(episode.number)", model.mode == .dub ? "Dub" : nil].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .lineLimit(1)
            .shadow(color: .black.opacity(0.5), radius: 5)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            if model.episodes.count > 1 {
                Button { model.toggleEpisodes() } label: { Label("Episodes", systemImage: "sidebar.right").font(.system(size: 15, weight: .medium)) }
                    .buttonStyle(IconButtonStyle(isOn: model.showsSidebar))
                    .help(model.showsSidebar ? "Hide Episodes (E)" : "Show Episodes (E)")
            }
        }
        .padding(.leading, isFull ? 18 : 84)
        .padding(.trailing, 16)
        .frame(height: 52)
        .opacity(model.isScrubbing ? 0 : 1)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in isFull = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in isFull = false }
    }
}

// MARK: - The bar

private struct ControlBar: View {
    let model: PlayerModel
    @State private var width: CGFloat = 780

    /// In a small window beside the episodes: only what's needed (the menu bar has the rest).
    private var isTight: Bool { width < 620 }

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                HStack(spacing: 4) {
                    Volume(model: model, showsLine: !isTight)
                    Spacer(minLength: 0)
                    PlayerMenuButton(title: "Subtitles", symbol: model.subtitlesEnabled && model.hasSubtitles ? "captions.bubble.fill" : "captions.bubble",
                                     isEnabled: model.hasSubtitles, content: { PlayerMenus.subtitles(model) }, onOpen: { model.menuOpened($0) })
                    if !isTight { AirPlayButton(model: model) }
                    if model.canUsePictureInPicture, !isTight {
                        Button { model.togglePictureInPicture() } label: {
                            Label("Picture in Picture", systemImage: model.isPictureInPictureActive ? "pip.exit" : "pip.enter")
                        }
                        .buttonStyle(IconButtonStyle())
                        .help("Picture in Picture (P)")
                    }
                    PlayerMenuButton(title: "Speed, Quality and More", symbol: "gearshape",
                                     content: { PlayerMenus.options(model) }, onOpen: { model.menuOpened($0) })
                    FullScreen()
                }
                Transport(model: model, gap: isTight ? 3 : 10)
            }
            .font(.system(size: 14.5, weight: .medium))
            HStack(spacing: 12) {
                time(isRemaining: false)
                PlayerScrubber(model: model)
                time(isRemaining: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .padding(.bottom, 9)
        .frame(maxWidth: 780)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = $0 }
        .contentShape(.rect(cornerRadius: 22))
        .onTapGesture {} // (between its buttons: not the picture's)
        .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
        .onPointer { model.pointerIsOnControls = $0 }
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }

    /// As wide as the longest it'll be, so the line between never moves.
    private func time(isRemaining: Bool) -> some View {
        let whole = TimeFormat.string(max(model.duration, 0)), shown = model.displayTime
        return Text((isRemaining ? "−" : "") + whole)
            .hidden()
            .overlay(alignment: isRemaining ? .trailing : .leading) {
                Text(model.duration <= 0 ? "-:--" : isRemaining ? "−" + TimeFormat.string(max(model.duration - shown, 0)) : TimeFormat.string(shown)).fixedSize()
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
            .accessibilityHidden(true)
    }
}

/// The episode before, back ten, play, on ten, the episode after.
private struct Transport: View {
    let model: PlayerModel
    let gap: CGFloat

    var body: some View {
        let isWaiting = model.phase == .loading, showsPause = model.isPlaying || isWaiting
        HStack(spacing: gap) {
            button("Previous Episode", "backward.end.fill", size: 13, help: "Previous Episode (⌘←)") { model.previous() }.disabled(!model.hasPrevious)
            button("Back 10 Seconds", "gobackward.10", size: 17, help: "Back 10 Seconds (←)") { model.skip(by: -10) }
            Button { model.toggleByHand() } label: {
                Label(showsPause ? "Pause" : "Play", systemImage: showsPause ? "pause.fill" : "play.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.downUp))
            }
            .buttonStyle(IconButtonStyle(size: 42))
            .disabled(isWaiting)
            .help(showsPause ? "Pause (Space)" : "Play (Space)")
            button("Forward 10 Seconds", "goforward.10", size: 17, help: "Forward 10 Seconds (→)") { model.skip(by: 10) }
            button("Next Episode", "forward.end.fill", size: 13, help: "Next Episode (⌘→)") { model.next() }.disabled(!model.hasNext)
        }
    }

    private func button(_ name: String, _ symbol: String, size: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(name, systemImage: symbol).font(.system(size: size, weight: .medium)) }
            .buttonStyle(IconButtonStyle(size: 34))
            .help(help)
    }
}

private struct Volume: View {
    let model: PlayerModel
    let showsLine: Bool
    @State private var width: CGFloat = 76

    private var symbol: String {
        if model.isMuted || model.volume == 0 { return "speaker.slash.fill" }
        return model.volume < 0.34 ? "speaker.wave.1.fill" : model.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        let level = model.isMuted ? 0 : CGFloat(model.volume)
        HStack(spacing: 3) {
            Button { model.toggleMute() } label: { Label(model.isMuted ? "Unmute" : "Mute", systemImage: symbol).contentTransition(.symbolEffect(.replace)) }
                .buttonStyle(IconButtonStyle())
                .help(model.isMuted ? "Unmute (M)" : "Mute (M)")
            if showsLine { ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.24)).frame(height: 4)
                Capsule().fill(.white).frame(width: max(width * level, 4), height: 4)
                Circle().fill(.white).frame(width: 11, height: 11).shadow(color: .black.opacity(0.3), radius: 2, y: 1).offset(x: (width - 11) * level)
            }
            .frame(width: 76, height: 30)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = max($0, 1) }
            .gesture(DragGesture(minimumDistance: 0).onChanged { model.setVolume(Float(($0.location.x - 5.5) / (width - 11))) })
            .accessibilityRepresentation { Slider(value: Binding(get: { Double(model.volume) }, set: { model.setVolume(Float($0)) }), in: 0...1).accessibilityLabel("Volume") } }
        }
    }
}

private struct FullScreen: View {
    @State private var isFull = PlayerWindow.isFullScreen

    var body: some View {
        Button { PlayerWindow.toggleFullScreen() } label: {
            Label(isFull ? "Exit Full Screen" : "Full Screen", systemImage: isFull ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
        .buttonStyle(IconButtonStyle())
        .help(isFull ? "Exit Full Screen (F)" : "Full Screen (F)")
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in isFull = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in isFull = false }
    }
}

// MARK: - On the picture

/// Skip Opening, or the next episode: in the corner, clear of the bar when it's up.
private struct Offers: View {
    let model: PlayerModel
    let bottom: CGFloat

    var body: some View {
        let hasRoom = !model.isScrubbing && !model.isFailed
        Group {
            if hasRoom, let next = model.upNext {
                UpNextCard(model: model, episode: next)
            } else if hasRoom, let skip = model.activeSkip {
                Button { model.performSkip() } label: {
                    HStack(spacing: 7) {
                        Text(skip.label)
                        Image(systemName: "forward.fill").font(.system(size: 11))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .contentShape(.capsule)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .help("\(skip.label) (S)")
                .accessibilityIdentifier("player.skip")
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)))
        .padding(.trailing, 24)
        .padding(.bottom, bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.smooth(duration: 0.3), value: model.activeSkip)
        .animation(.smooth(duration: 0.3), value: model.showsUpNext)
        .animation(.smooth(duration: 0.2), value: bottom)
    }
}

/// Paused or playing, big and gone again: what a click on the picture (or Space) did.
private struct PlayPulse: View {
    let model: PlayerModel
    @State private var symbol = "pause.fill"
    @State private var shows = false
    @State private var turn = 0

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 34, weight: .semibold))
            .frame(width: 84, height: 84)
            .background(.black.opacity(0.45), in: .circle)
            .scaleEffect(shows ? 1 : 1.25)
            .opacity(shows ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: model.toggles) {
                symbol = model.player.timeControlStatus == .paused ? "pause.fill" : "play.fill"
                turn += 1
                withAnimation(nil) { shows = true }
            }
            .task(id: turn) {
                guard turn > 0 else { return }
                try? await Task.sleep(for: .seconds(0.28))
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.35)) { shows = false } }
            }
    }
}

// MARK: - The episodes

/// The episodes down the side, from the one that's playing; a click plays another.
private struct EpisodeSidebar: View {
    let model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Episodes").font(.system(size: 15, weight: .bold))
                    Text(model.anime.title).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { model.showsSidebar = false } label: { Label("Hide Episodes", systemImage: "xmark").font(.system(size: 12, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 28))
                    .help("Hide Episodes (E)")
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .frame(height: 52)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                            EpisodeRow(model: model, episode: episode, isCurrent: offset == model.index) { if offset != model.index { model.play(at: offset) } }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .contentMargins(.vertical, 8, for: .scrollContent)
                .onAppear { reader.scrollTo(model.episode.listID, anchor: .top) }
                .onChange(of: model.index) { withAnimation(.smooth) { reader.scrollTo(model.episode.listID, anchor: .center) } }
                .toolbarOverJump(model: model, reader: reader)
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color(white: 0.11))
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.1)).frame(width: 1) }
        .environment(\.colorScheme, .dark)
    }
}

private extension View {
    /// "Go to 601 – 700", for a show with more than anyone would scroll through.
    func toolbarOverJump(model: PlayerModel, reader: ScrollViewProxy) -> some View {
        let stops = EpisodeJump.stops(model.episodes)
        return safeAreaInset(edge: .top, spacing: 0) {
            if !stops.isEmpty {
                HStack {
                    Menu("Go to Episode…") {
                        ForEach(stops) { stop in
                            Button(stop.title) { withAnimation(.smooth) { reader.scrollTo(model.episodes[stop.id].listID, anchor: .top) } }
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Color(white: 0.11))
            }
        }
    }
}

private struct EpisodeRow: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    let play: () -> Void
    @State private var isUnder = false
    @Environment(HistoryStore.self) private var history

    var body: some View {
        let progress = history.progress(for: model.anime, episode: episode)
        let lines = EpisodeLines(episode, progress: progress, isCurrent: isCurrent)
        Button(action: play) {
            HStack(spacing: 12) {
                EpisodeStill(episode: episode, fallback: model.anime.poster)
                    .frame(width: 118, height: 66)
                    .overlay { Color.black.opacity(isCurrent ? 0.45 : isUnder ? 0.35 : lines.isWatched ? 0.35 : 0) }
                    .overlay {
                        if isCurrent {
                            Image(systemName: "waveform").font(.system(size: 18, weight: .bold)).symbolEffect(.variableColor.iterative, options: .repeating, isActive: model.isPlaying)
                        } else if isUnder {
                            Image(systemName: "play.fill").font(.system(size: 16, weight: .bold))
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let progress, progress.fraction > 0.02, !progress.isFinished { ProgressFoot(fraction: progress.fraction, inset: 6) }
                    }
                    .clipShape(.rect(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(lines.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    if let meta = lines.meta {
                        Text(meta).font(.system(size: 11, weight: isCurrent ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                }
                .opacity(lines.isWatched ? 0.65 : 1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(7)
            .background(.white.opacity(isCurrent ? 0.13 : isUnder ? 0.07 : 0), in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isUnder)
        .onPointer { isUnder = $0 }
        .help(episode.overview ?? "")
        .accessibilityLabel(lines.title)
        .accessibilityValue(lines.meta ?? "")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
#endif
