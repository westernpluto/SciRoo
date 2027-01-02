import SwiftUI

/// A screen that's taller than it's wide (iPhone Duo closed or open on end, any iPhone upright, the
/// page to the left of the Duo's hinge): the picture under the buttons along the top, as wide as the
/// screen, and the rest of the screen for everything else. Nothing's over the picture, and nothing's
/// left black but the sides of a narrow one.
nonisolated struct StandingLayout: Equatable, Sendable {
    var picture: CGRect
    /// All that's under it.
    var panel: CGRect
    /// Room for one row of episodes, not a list.
    var isLow: Bool

    /// Nil on a wide screen. `bar`: how far in from the edges buttons along the top go (clear of the
    /// clock and the camera).
    static func make(screen: CGSize, bar: EdgeInsets, video: CGSize) -> StandingLayout? {
        guard screen.width >= 280, screen.height > screen.width * 1.1 else { return nil } // (narrower isn't a screen)
        let shape = video.width > 0 && video.height > 0 ? video.width / video.height : 16 / 9
        let top = bar.top + 44 + 10
        // (an old 4:3 show, or one filmed on end, would leave the rest too little: it takes 328 points
        // to have all of a row of episodes under everything else)
        let width = min(screen.width, min(screen.height * 0.44, screen.height - top - 328) * shape), height = width / shape
        let picture = CGRect(x: ((screen.width - width) / 2).settled, y: top, width: width.settled, height: height.settled)
        let panel = CGRect(x: 0, y: picture.maxY, width: screen.width, height: screen.height - picture.maxY)
        return StandingLayout(picture: picture, panel: panel, isLow: panel.height < 400)
    }
}

#if os(iOS)
// MARK: - Under the picture

/// The title and menus, the time line, the buttons, then the episodes. It stays for as long as you
/// like: a touch of the picture puts it away, for just the picture.
struct StandingPanel: View {
    let model: PlayerModel
    let layout: StandingLayout
    /// Kept by the system at the foot.
    let bottom: CGFloat
    @State private var jump: Int?

    var body: some View {
        let isShown = model.showsStanding
        VStack(spacing: layout.isLow ? 8 : 14) {
            PlayerDeck(model: model, isLow: layout.isLow, jump: layout.isLow ? $jump : nil)
                .padding(.horizontal, PlayerMetrics.margin)
                .zIndex(1) // (the time line's picture goes over what's above and below)
            if model.episodes.count < 2 {
                PanelAbout(model: model, bottom: bottom)
            } else if layout.isLow {
                EpisodeList(model: model, axis: .horizontal, margin: PlayerMetrics.margin, cardWidth: 150, jump: $jump) { if $0 != model.index { model.play(at: $0) } }
            } else {
                PanelEpisodes(model: model, columns: layout.panel.width > 600 ? 2 : 1, bottom: bottom + 12)
            }
        }
        .padding(.top, layout.isLow ? 8 : 14)
        .frame(width: layout.panel.width, height: layout.panel.height, alignment: .top)
        .overlay(alignment: .bottom) {
            PanelUpNext(model: model).padding(.bottom, bottom + 8)
        }
        .background { EpisodeGlow(model: model) }
        .offset(y: isShown ? 0 : 20)
        .opacity(isShown ? 1 : 0)
        .animation(EpisodesLayout.motion, value: model.controlsVisible)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .position(x: layout.panel.midX, y: layout.panel.midY)
    }
}

/// What the player's worked with, where it has room of its own.
struct PlayerDeck: View {
    let model: PlayerModel
    var isLow = false
    /// What this episode's about, under its name.
    var showsOverview = false
    /// A way to go far down a row of episodes, for want of a heading to have it in.
    var jump: Binding<Int?>?

    var body: some View {
        VStack(spacing: isLow ? 8 : 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: PlayerMetrics.gap) {
                    PlayerTitle(model: model)
                    PlayerTools(model: model, jump: jump)
                }
                if showsOverview, let overview = model.episode.overview {
                    Text(overview).font(.footnote).foregroundStyle(.white.opacity(0.6)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            PlayerTimeBar(model: model)
                .zIndex(1)
            TransportControls(model: model, size: isLow ? .compact : .regular)
                .frame(maxWidth: .infinity)
        }
    }
}

/// "Episodes", a way to go far down a long list, and the list.
struct PanelEpisodes: View {
    let model: PlayerModel
    var columns = 1
    var bottom: CGFloat = 40
    /// The heading's height, where it's level with something else.
    var heading: CGFloat = PlayerMetrics.button
    @State private var jump: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: PlayerMetrics.gap) {
                Text("Episodes").font(.title3.weight(.bold)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                EpisodeJump(stops: EpisodeJump.stops(model.episodes), isGlass: false) { jump = $0 }
                Spacer(minLength: 0)
            }
            .frame(height: heading)
            .padding(.horizontal, PlayerMetrics.margin)
            .zIndex(1)
            // (at the top of a page a list reaches on up under the clock, over its own heading)
            EpisodeList(model: model, axis: .vertical, margin: PlayerMetrics.margin, bottom: bottom, columns: columns, jump: $jump) { if $0 != model.index { model.play(at: $0) } }
                .clipped()
        }
    }
}

/// The next episode, over the foot of the list (the list doesn't move for it).
struct PanelUpNext: View {
    let model: PlayerModel

    var body: some View {
        Group {
            if !model.isFailed, let next = model.upNext {
                UpNextCard(model: model, episode: next)
                    .transition(.opacity.combined(with: .offset(y: 16)))
            }
        }
        .animation(.smooth(duration: 0.35), value: model.showsUpNext)
    }
}

/// Skip Opening, in the corner of the picture the subtitles aren't in.
struct PictureSkip: View {
    let model: PlayerModel
    let picture: CGRect

    var body: some View {
        Group {
            if model.showsStanding, !model.isScrubbing, model.upNext == nil, let skip = model.activeSkip {
                SkipButton(label: skip.label) { model.performSkip() }
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topTrailing)))
            }
        }
        .padding(12)
        .frame(width: picture.width, height: picture.height, alignment: .topTrailing)
        .position(x: picture.midX, y: picture.midY)
        .animation(.smooth(duration: 0.35), value: model.activeSkip)
    }
}

/// A movie, with no episodes to list: its poster, and what it's about.
struct PanelAbout: View {
    let model: PlayerModel
    var bottom: CGFloat = 20
    @State private var info: ShowInfo?

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                PosterImage(anime: model.anime, url: info?.cover, cornerRadius: 12).frame(width: 96, height: 144)
                VStack(alignment: .leading, spacing: 6) {
                    if let info { ShowStatsLine(info: info) }
                    if let synopsis = info?.synopsis { Text(synopsis).font(.footnote).lineSpacing(2).foregroundStyle(.white.opacity(0.65)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, PlayerMetrics.margin)
            .padding(.top, 8)
            .padding(.bottom, bottom)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .task(id: model.anime.id) {
            info = model.anime.malID.flatMap { ShowInfoProvider.cached(malID: $0) }
            if info == nil { info = await Catalog.showInfo(for: model.anime) }
        }
    }
}

// MARK: - iPhone Duo, half open

/// Beside the picture's page (book pose), all of the episodes; under it (laptop pose), what the
/// player's worked with in as few rows as it takes, and a row of episodes.
struct PanelControls: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var bar = EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24)
    @State private var jump: Int?

    var body: some View {
        GeometryReader { proxy in
            Group {
                if proxy.size.width > proxy.size.height * 1.1 { laptop } else { book }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottomTrailing) { PanelUpNext(model: model).padding(PlayerMetrics.margin) }
        }
        .ignoresSafeArea()
        .background { TopBarRegion { bar = $0 }.allowsHitTesting(false).ignoresSafeArea() }
        .background { EpisodeGlow(model: model, isBeside: true).ignoresSafeArea() }
    }

    @ViewBuilder
    private var book: some View {
        Group {
            if model.episodes.count > 1 { PanelEpisodes(model: model) } else { PanelAbout(model: model).padding(.top, PlayerMetrics.button) }
        }
        .padding(.top, bar.top) // (level with the clock)
    }

    private var laptop: some View {
        VStack(spacing: 14) {
            VStack(spacing: 14) {
                HStack(spacing: PlayerMetrics.gap) {
                    CloseButton(close: close)
                    ScreenButtons(model: model)
                    PlayerTitle(model: model).padding(.leading, 4)
                    PlayerTools(model: model)
                }
                PlayerTimeBar(model: model)
                    .zIndex(1)
                TransportControls(model: model, size: .regular)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, PlayerMetrics.margin)
            .zIndex(1)
            if model.episodes.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: PlayerMetrics.gap) {
                        Text("Episodes").font(.title3.weight(.bold)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                        EpisodeJump(stops: EpisodeJump.stops(model.episodes), isGlass: false) { jump = $0 }
                        Spacer(minLength: 0)
                        if model.upNext == nil, let skip = model.activeSkip {
                            SkipButton(label: skip.label) { model.performSkip() }.transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }
                    .frame(height: PlayerMetrics.button)
                    .padding(.horizontal, PlayerMetrics.margin)
                    .animation(.smooth(duration: 0.35), value: model.activeSkip)
                    EpisodeList(model: model, axis: .horizontal, margin: PlayerMetrics.margin, jump: $jump) { if $0 != model.index { model.play(at: $0) } }
                }
            } else {
                PanelAbout(model: model)
            }
        }
        .padding(.top, 16)
    }
}

/// On the half with the picture: in book pose the buttons over it and everything it's worked with
/// under it, and either way what has to be said.
struct StageControls: View {
    let model: PlayerModel
    let close: () -> Void
    @State private var frame = ScreenFrame()
    @State private var bar = EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24)

    var body: some View {
        ZStack {
            if let standing = model.standing {
                HStack(spacing: PlayerMetrics.gap) {
                    CloseButton(close: close)
                    ScreenButtons(model: model)
                }
                .padding(.leading, PlayerMetrics.margin)
                .padding(.top, bar.top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if !model.isFailed {
                    PlayerDeck(model: model, showsOverview: true)
                        .padding(.horizontal, PlayerMetrics.margin)
                        .padding(.bottom, 20)
                        .frame(width: standing.panel.width, height: standing.panel.height)
                        .background { EpisodeGlow(model: model) }
                        .position(x: standing.panel.midX, y: standing.panel.midY)
                    PictureSkip(model: model, picture: standing.picture)
                }
            }
            PlayerMessages(model: model, top: model.standing.map { $0.picture.minY + 12 } ?? 24, isLowered: false)
            if case .failed(let error) = model.phase {
                PlayerErrorCard(model: model, error: error)
                    .padding(PlayerMetrics.margin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        // (all of its half, whatever's in it: what's in it depends on how large that is)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TopBarRegion { bar = $0 }.allowsHitTesting(false) }
        .ignoresSafeArea()
        .background { Color.clear.onGeometryChange(for: ScreenFrame.self) { ScreenFrame($0) } action: { frame = $0 } }
        .onChange(of: StandingLayout.make(screen: frame.size, bar: bar, video: model.videoSize), initial: true) { _, layout in
            model.setStanding(layout, isHalf: true)
        }
    }
}
#endif
