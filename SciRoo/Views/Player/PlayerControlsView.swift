import SwiftUI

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
        .onChange(of: zIndex, initial: true) { _, newValue in
            model.setControlsOverlaid(newValue != 0)
        }
    }
}

// MARK: - Flat display: chrome over the picture

private struct OverlayControls: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var chrome = ChromeInsets()
    @State private var burst: SeekBurst?
    /// Locked, and touched: the way to unlock it shows for a moment.
    @State private var showsUnlock = false
    @State private var showsEpisodes = false
    @GestureState private var isHeld = false
    @State private var size = CGSize(width: 466, height: 678)

    var body: some View {
        ZStack {
            gestureLayer

            if let burst { SeekBurstView(burst: burst).transition(.opacity) }

            if model.controlsVisible, !model.isLocked {
                // (the darkening behind them is the video's: see VideoStageView)
                VStack(spacing: 0) {
                    // out of the way of the picture you're dragging through
                    PlayerTopBar(model: model, close: close)
                        .padding(.top, chrome.top)
                        .padding(.leading, chrome.leading)
                        .padding(.trailing, chrome.trailing)
                        .opacity(model.isScrubbing ? 0 : 1)
                    Spacer(minLength: 12)
                    TransportControls(model: model, prominent: true)
                        .opacity(model.isScrubbing ? 0 : 1)
                    Spacer(minLength: 12)
                    PlayerScrubber(model: model)
                    TimeRow(model: model) {
                        QuickControls(model: model, showsEpisodes: $showsEpisodes)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .animation(.easeInOut(duration: 0.15), value: model.isScrubbing)
                .background {
                    // Keep the top bar clear of camera occlusions (reserved regions).
                    Color.clear.onGeometryChange(for: ChromeInsets.self) { proxy in
                        ChromeInsets.read(proxy, padding: 16)
                    } action: { newValue in
                        chrome = newValue
                    }
                }
                .transition(.opacity)
            }

            VStack {
                if model.isFast {
                    Label("2×", systemImage: "forward.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect()
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let toast = model.toast {
                    ToastView(text: toast).transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            .padding(.top, model.controlsVisible && !model.isLocked ? PlayerTopBar.height(inWidth: size.width) : 12)
            .allowsHitTesting(false)
            .animation(.smooth, value: model.toast)
            .animation(.smooth, value: model.isFast)

            if !model.isScrubbing, !model.isLocked {
                Group {
                    if let next = model.upNext {
                        // a phone on its side: beside the buttons in the middle, not over them
                        UpNextCard(model: model, episode: next, isSmall: model.controlsVisible && size.height < 480)
                    } else if let skip = model.activeSkip {
                        SkipButton(interval: skip) { model.performSkip() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 20)
                .padding(.bottom, model.controlsVisible ? 92 : 24)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomTrailing)))
            }

            if model.isLocked, showsUnlock {
                Button("Unlock", systemImage: "lock.open.fill") {
                    model.isLocked = false
                    showsUnlock = false
                    model.showControls()
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 24)
                .transition(.opacity)
                .accessibilityIdentifier("player.unlock")
            }

            if case .failed(let error) = model.phase {
                PlayerErrorCard(model: model, error: error, close: close)
                    .padding(24)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .animation(.smooth, value: model.activeSkip)
        .animation(.smooth, value: model.showsUpNext)
        .animation(.easeOut(duration: 0.2), value: burst == nil)
        .animation(.easeInOut(duration: 0.2), value: showsUnlock)
        .task(id: burst) {
            guard burst != nil else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { burst = nil }
        }
        .task(id: model.isLocked) {
            // shown as it locks, so you know how to unlock it
            guard model.isLocked else { return }
            showsUnlock = true
        }
        .task(id: showsUnlock) {
            guard showsUnlock else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsUnlock = false }
        }
        .onDisappear { model.isLocked = false } // folded: the panel has no lock
        .sheet(isPresented: $showsEpisodes) { PlayerEpisodesSheet(model: model) }
    }

    /// Tap toggles the controls; double-tap a side skips ten seconds, and each tap after it ten
    /// more; hold for twice the speed; pinch to fill the screen.
    private var gestureLayer: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(.rect)
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    guard !model.isLocked else { return showsUnlock = true }
                    skip(forward: location.x >= proxy.size.width / 2, times: burst == nil ? 1 : 2)
                }
                .onTapGesture(coordinateSpace: .local) { location in
                    if model.isLocked {
                        showsUnlock.toggle()
                    } else if let burst, burst.isForward == (location.x >= proxy.size.width / 2) {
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
                    model.videoFill = value.magnification > 1
                }, isEnabled: !model.isLocked)
        }
        .ignoresSafeArea()
        .onChange(of: isHeld) { _, held in
            if held { model.beginFast() } else { model.endFast() }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.isFast) { _, fast in fast }
        .accessibilityAction(named: "Show Controls") { model.showControls() }
    }

    private func skip(forward: Bool, times: Int) {
        let seconds = 10 * times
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

/// The time played and left, with what goes between them.
private struct TimeRow<Middle: View>: View {
    let model: PlayerModel
    @ViewBuilder var middle: Middle

    var body: some View {
        HStack(spacing: 8) {
            Text(TimeFormat.string(model.displayTime))
                .frame(maxWidth: .infinity, alignment: .leading)
            middle
            Text(model.duration > 0 ? "−" + TimeFormat.string(max(model.duration - model.displayTime, 0)) : "--:--")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.footnote.weight(.medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.85))
        .accessibilityElement(children: .contain)
    }
}

/// Speed, the episodes, and the lock, under the time line.
private struct QuickControls: View {
    let model: PlayerModel
    @Binding var showsEpisodes: Bool

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                SpeedPicker(model: model)
            } label: {
                Text(SpeedPicker.label(model.speed))
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .foregroundStyle(model.speed == 1 ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .frame(minWidth: 44, minHeight: 36)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Speed, \(SpeedPicker.label(model.speed))")
            if model.episodes.count > 1 {
                button("Episodes", "rectangle.stack") { showsEpisodes = true }
            }
            button("Lock Controls", "lock") {
                model.isLocked = true
                if model.controlsVisible { model.toggleControls() }
            }
        }
        .buttonStyle(.plain)
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 36)
                .contentShape(.rect)
        }
    }
}

// MARK: - Folded: a dedicated control panel

private struct PanelControls: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            // Book pose → tall panel beside the video; laptop pose → wide, short panel below it.
            let wide = proxy.size.width > proxy.size.height * 1.3
            VStack(alignment: .leading, spacing: 14) {
                PlayerTopBar(model: model, close: close)
                VStack(spacing: 2) {
                    PlayerScrubber(model: model)
                    TimeRow(model: model) { EmptyView() }
                }
                .zIndex(1) // its picture goes over what's above
                HStack {
                    Spacer(minLength: 0)
                    TransportControls(model: model, prominent: false)
                    Spacer(minLength: 0)
                }
                if let next = model.upNext {
                    UpNextCard(model: model, episode: next)
                        .frame(maxWidth: .infinity)
                } else if let skip = model.activeSkip {
                    SkipButton(interval: skip) { model.performSkip() }
                        .frame(maxWidth: .infinity)
                }
                if case .failed(let error) = model.phase {
                    PlayerErrorCard(model: model, error: error, close: close)
                }
                if let toast = model.toast {
                    ToastView(text: toast).frame(maxWidth: .infinity)
                }
                UpNextList(model: model, horizontal: wide)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color(.systemBackground).opacity(0.97))
        .animation(.smooth, value: model.activeSkip)
        .animation(.smooth, value: model.showsUpNext)
        .animation(.smooth, value: model.toast)
    }
}

private struct UpNextList: View {
    let model: PlayerModel
    let horizontal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Episodes")
                .font(.headline)
            if horizontal {
                // stills when there's the height for them
                ViewThatFits(in: .vertical) {
                    list(spacing: 12) { offset, episode in
                        PlayerEpisodeCard(model: model, episode: episode, isCurrent: offset == model.index)
                    }
                    list(spacing: 8) { offset, episode in EpisodeChip(episode: episode, isCurrent: offset == model.index) }
                }
            } else {
                list(spacing: 10) { offset, episode in
                    PlayerEpisodeRow(model: model, episode: episode, isCurrent: offset == model.index)
                }
            }
        }
    }

    private func list(spacing: CGFloat, @ViewBuilder label: @escaping (Int, Episode) -> some View) -> some View {
        ScrollViewReader { reader in
            ScrollView(horizontal ? .horizontal : .vertical) {
                // lazy: a long runner has over a thousand of these
                let episodes = ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                    Button {
                        if offset != model.index { model.play(at: offset) }
                    } label: {
                        label(offset, episode)
                    }
                    .buttonStyle(.plain)
                }
                if horizontal {
                    LazyHStack(alignment: .top, spacing: spacing) { episodes }
                } else {
                    LazyVStack(alignment: .leading, spacing: spacing) { episodes }
                }
            }
            .scrollIndicators(.hidden)
            .onAppear { reader.scrollTo(model.episode.listID, anchor: .center) }
            .onChange(of: model.index) { _, _ in
                withAnimation { reader.scrollTo(model.episode.listID, anchor: .center) }
            }
        }
    }
}

private struct EpisodeChip: View {
    let episode: Episode
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "play.fill" : "play")
                .font(.caption)
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text("Episode \(episode.number)")
                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isCurrent ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.fill.tertiary),
                    in: .rect(cornerRadius: 10))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - Shared pieces

struct PlayerTopBar: View {
    let model: PlayerModel
    let close: () -> Void

    /// The room it takes, for what has to clear it (messages, subtitles along the top).
    static func height(inWidth width: CGFloat) -> CGFloat { width < 552 ? 112 : 64 }

    /// Too narrow for the title between the buttons: it goes under them.
    @State private var isNarrow = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                closeButton
                if isNarrow { Spacer(minLength: 0) } else { title }
                PlayerOptions(model: model)
            }
            if isNarrow { title.padding(.horizontal, 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width < 520 } action: { isNarrow = $0 }
    }

    private var closeButton: some View {
        Button(action: close) {
            Label("Close", systemImage: "chevron.down")
        }
        .labelStyle(BarIconStyle())
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .accessibilityIdentifier("player.close")
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.anime.title)
                .font(.headline)
                .lineLimit(1)
            Text(["Episode \(model.episode.number)", model.mode.label, model.episode.title].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The subtitles and playback menus, and Picture in Picture. Each menu is its own view, reading
/// only what it shows, so a change elsewhere (a download's progress, the time) never redraws a
/// menu while it's open.
private struct PlayerOptions: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 8) {
            if model.canAirPlay { AirPlayButton() }
            SubtitlesMenu(model: model)
            PlaybackMenu(model: model)
            if model.canUsePictureInPicture {
                Button { model.togglePictureInPicture() } label: {
                    Label("Picture in Picture", systemImage: model.isPictureInPictureActive ? "pip.exit" : "pip.enter")
                }
            }
        }
        .labelStyle(BarIconStyle())
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
    }
}

/// The top bar's icons in a square of one size, so its buttons are too (a chevron's narrower
/// than a gear). Menus' own items keep their titles.
private struct BarIconStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.frame(width: 24, height: 24)
    }
}

private struct SubtitlesMenu: View {
    let model: PlayerModel

    var body: some View {
        Menu {
            Toggle("Show Subtitles", systemImage: "captions.bubble", isOn: Binding(
                get: { model.subtitlesEnabled },
                set: { model.setSubtitlesEnabled($0) }))
            if model.subtitleTracks.count > 1 {
                Picker("Track", selection: Binding(
                    get: { model.selectedSubtitle },
                    set: { if let track = $0 { model.selectSubtitle(track) } })) {
                    ForEach(model.subtitleTracks) { track in
                        Text(track.label).tag(Optional(track))
                    }
                }
            }
            // for a file that's off from its video: a quarter second a tap, the menu staying open
            if model.canTimeSubtitles {
                Section("Timing: \(SubtitleTiming.describe(model.subtitleDelay))") {
                    Button("Earlier", systemImage: "backward") { model.nudgeSubtitles(by: -SubtitleTiming.step) }
                        .menuActionDismissBehavior(.disabled)
                    Button("Later", systemImage: "forward") { model.nudgeSubtitles(by: SubtitleTiming.step) }
                        .menuActionDismissBehavior(.disabled)
                    if model.subtitleDelay != 0 {
                        Button("On Time", systemImage: "arrow.counterclockwise") { model.setSubtitleDelay(0) }
                    }
                }
            }
        } label: {
            Label("Subtitles", systemImage: model.subtitlesEnabled ? "captions.bubble.fill" : "captions.bubble")
        }
        .disabled(!model.hasSubtitles)
    }
}

private struct PlaybackMenu: View {
    let model: PlayerModel

    var body: some View {
        Menu {
            Picker("Quality", selection: Binding(get: { model.quality }, set: { model.setQuality($0) })) {
                Text("Auto").tag(0)
                ForEach(model.variants.filter { $0.height > 0 }) { variant in
                    Text(variant.label).tag(variant.height)
                }
            }
            Picker("Audio", selection: Binding(get: { model.mode }, set: { model.switchMode(to: $0) })) {
                ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
            }
            // another source's copy of this episode, from where you are (missing subtitles…)
            Picker("Source", selection: Binding(get: { model.currentSource }, set: { model.switchSource(to: $0) })) {
                ForEach(model.sourceChoices) { Text($0.name).tag($0) }
            }
            .pickerStyle(.menu)
            SpeedPicker(model: model).pickerStyle(.menu)
            SleepTimerPicker(model: model).pickerStyle(.menu)
            Toggle("Zoom to Fill", systemImage: "arrow.up.left.and.arrow.down.right", isOn: Binding(
                get: { model.videoFill },
                set: { model.videoFill = $0 }))
            if model.canSwitchServer {
                Button("Try Another Server", systemImage: "arrow.triangle.2.circlepath") {
                    model.switchServer()
                }
            }
            if model.stream?.isOffline == false {
                // for reporting a problem with a stream: where it comes from, and what its host wants
                Button("Copy Stream Link", systemImage: "link") {
                    UIPasteboard.general.string = model.streamReport
                    model.flash("Stream link copied")
                }
            }
            // the download's state, never its live percentage (its ticks would redraw the menu)
            switch model.download?.state {
            case .finished?:
                Label("Downloaded", systemImage: "arrow.down.circle.fill")
            case .downloading?, .queued?:
                Label("Downloading…", systemImage: "arrow.down.circle")
            case .paused?:
                Button("Resume Download", systemImage: "arrow.down.circle") { model.downloadEpisode() }
            default:
                Button("Download Episode", systemImage: "arrow.down.circle") { model.downloadEpisode() }
            }
        } label: {
            Label("Playback Options (\(model.qualityLabel))", systemImage: "gearshape")
        }
    }
}

private struct TransportControls: View {
    let model: PlayerModel
    let prominent: Bool

    /// Loading or buffering: the play button says so.
    private var isWaiting: Bool { model.isBuffering || model.phase == .loading }

    var body: some View {
        HStack(spacing: prominent ? 28 : 18) {
            button("Previous Episode", "backward.end.fill", enabled: model.hasPrevious) { model.previous() }
            button("Back 10 Seconds", "gobackward.10") { model.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [])

            Button { model.togglePlay() } label: {
                Label(model.isPlaying ? "Pause" : "Play", systemImage: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: prominent ? 34 : 26, weight: .semibold))
                    .frame(width: prominent ? 52 : 40, height: prominent ? 52 : 40)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(isWaiting ? 0 : 1)
                    .overlay {
                        if isWaiting { ProgressView().controlSize(prominent ? .large : .regular).tint(.white) }
                    }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.space, modifiers: [])

            button("Forward 10 Seconds", "goforward.10") { model.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            button("Next Episode", "forward.end.fill", enabled: model.hasNext) { model.next() }
        }
        .labelStyle(.iconOnly)
        .disabled(model.phase == .loading)
    }

    private func button(_ title: String, _ symbol: String, enabled: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: prominent ? 24 : 20, weight: .semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(!enabled)
    }
}

private struct SkipButton: View {
    let interval: AniSkip.Interval
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(interval.label, systemImage: "forward.fill")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .accessibilityIdentifier("player.skip")
    }
}

private struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect()
    }
}

private struct PlayerErrorCard: View {
    let model: PlayerModel
    let error: ProviderError
    let close: () -> Void
    @State private var showChallenge = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title)
                .foregroundStyle(.yellow)
            Text(error.localizedDescription)
                .multilineTextAlignment(.center)
            HStack {
                if error == .cloudflare {
                    Button("Verify", systemImage: "checkmark.shield") { showChallenge = true }
                }
                if case .noSources(let mode) = error {
                    Button("Try \(mode.toggled.label)", systemImage: "arrow.triangle.swap") {
                        model.switchMode(to: mode.toggled)
                    }
                }
                Menu("Source", systemImage: "arrow.triangle.branch") {
                    ForEach(model.sourceChoices.filter { $0 != model.currentSource }) { source in
                        Button(source.name) { model.switchSource(to: source) }
                    }
                }
                Button("Retry", systemImage: "arrow.clockwise") { model.retry() }
            }
            .buttonStyle(.glass)
        }
        .padding(20)
        .frame(maxWidth: 420)
        .glassEffect(in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.error")
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(source: model.currentSource, onSolved: {})
        }
        .task(id: error) {
            if error == .cloudflare, ChallengeThrottle.claim(model.currentSource) { showChallenge = true }
        }
        .onChange(of: ChallengeCenter.shared.solved) { _, _ in model.retry() }
    }
}

/// Insets that move the top bar out of occlusion reserved regions (such as the iPhone Duo outer
/// camera) — only as far as needed, sideways for a corner camera, down for a centered one.
nonisolated struct ChromeInsets: Equatable, Sendable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    static func read(_ proxy: GeometryProxy, padding: CGFloat) -> ChromeInsets {
        let size = proxy.size
        let band = CGRect(x: 0, y: 0, width: size.width, height: 64)
        var insets = ChromeInsets()
        for region in proxy.reservedRegions(kind: .occlusion) where region.frame.intersects(band) {
            let frame = region.frame
            if frame.maxX < size.width / 3 {
                insets.leading = max(insets.leading, frame.maxX - padding + 8)
            } else if frame.minX > size.width * 2 / 3 {
                insets.trailing = max(insets.trailing, size.width - frame.minX - padding + 8)
            } else {
                insets.top = max(insets.top, frame.maxY + 4)
            }
        }
        insets.leading = max(insets.leading, 0)
        insets.trailing = max(insets.trailing, 0)
        return insets
    }
}
