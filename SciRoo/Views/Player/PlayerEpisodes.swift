import SwiftUI

/// Where things go while the episodes are up: the picture smaller, still playing, and the list in
/// the room that leaves: under it on a tall screen, beside it on a wide one. Nothing's over
/// anything.
nonisolated struct EpisodesLayout: Equatable, Sendable {
    /// The title and the buttons: along the top of a tall screen, over the list on a wide one.
    var header: CGRect
    var picture: CGRect
    var list: CGRect
    /// The picture's own corners: round where it stands free, square where it meets the edges.
    var corner: CGFloat
    var isBeside: Bool

    static let motion = Animation.smooth(duration: 0.42)

    /// `bar`: how far in from the edges buttons along the top go (clear of the camera).
    static func make(screen: CGSize, safe: EdgeInsets, bar: EdgeInsets, video: CGSize) -> EpisodesLayout {
        let shape = video.width > 0 && video.height > 0 ? video.width / video.height : 16 / 9
        let button: CGFloat = 44, margin: CGFloat = 20
        if screen.width > screen.height * 1.1 {
            let width = min(max(screen.width * 0.4, 330), 440), left = screen.width - width - safe.trailing
            let top = max(safe.top + 8, bar.top)
            let room = CGRect(x: max(safe.leading, 24), y: safe.top, width: left - max(safe.leading, 24) - 12,
                              height: screen.height - safe.top - safe.bottom)
            let size = fitted(shape, in: CGSize(width: room.width, height: room.height - 32))
            return EpisodesLayout(header: CGRect(x: left + margin, y: top, width: width - margin * 2, height: button),
                                  picture: CGRect(x: room.midX - size.width / 2, y: (screen.height - size.height) / 2,
                                                  width: size.width, height: size.height),
                                  list: CGRect(x: left, y: top + button + 8, width: width, height: screen.height - top - button - 8),
                                  corner: 16, isBeside: true)
        }
        let header = CGRect(x: bar.leading, y: bar.top, width: screen.width - bar.leading - bar.trailing, height: button)
        // (an old 4:3 show would leave the list too little)
        let size = fitted(shape, in: CGSize(width: screen.width, height: screen.height * 0.42))
        let picture = CGRect(x: (screen.width - size.width) / 2, y: header.maxY + 14, width: size.width, height: size.height)
        return EpisodesLayout(header: header, picture: picture,
                              list: CGRect(x: 0, y: picture.maxY, width: screen.width, height: screen.height - picture.maxY),
                              corner: 0, isBeside: false)
    }

    private static func fitted(_ shape: CGFloat, in room: CGSize) -> CGSize {
        let width = min(room.width, room.height * shape)
        return CGSize(width: width, height: width / shape)
    }
}

/// The picture stepping aside for the episodes, and back: moved and scaled as it is, subtitles
/// and all, so nothing's laid out or drawn again on the way.
struct MakesRoomForEpisodes: ViewModifier {
    let model: PlayerModel
    @State private var frame = ScreenFrame()

    func body(content: Content) -> some View {
        let known = model.videoSize.width > 0 ? model.videoSize : CGSize(width: 16, height: 9)
        let picture = SubtitleOverlay.pictureRect(video: known, in: frame.size, fill: false)
        let layout = model.episodesLayout
        let place = model.episodesAreIn ? layout : nil
        let there = layout.map { picture.width > 0 ? $0.picture.width / picture.width : 1 } ?? 1
        let scale = place == nil ? 1 : there
        content
            .overlay {
                CornersOff(picture: picture, radius: (layout?.corner ?? 0) / there)
                    .opacity(place == nil ? 0 : 1)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            // (only as it's drawn: a view that knows it's moved lays itself out for the edges it's now at)
            .modifier(Moved(middle: CGPoint(x: frame.size.width / 2 - frame.safe.leading, y: frame.size.height / 2 - frame.safe.top), scale: scale,
                            by: place.map { CGSize(width: $0.picture.midX - frame.size.width / 2, height: $0.picture.midY - frame.size.height / 2) } ?? .zero)
                .ignoredByLayout())
            .onGeometryChange(for: ScreenFrame.self) { ScreenFrame($0) } action: { frame = $0 }
    }

    /// Scaled about the middle of the screen, then moved.
    nonisolated private struct Moved: GeometryEffect {
        var middle: CGPoint
        var scale: CGFloat
        var by: CGSize

        var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
            get { AnimatablePair(scale, by.animatableData) }
            set { (scale, by.animatableData) = (newValue.first, newValue.second) }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: -middle.x, y: -middle.y)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: middle.x + by.width, y: middle.y + by.height)))
        }
    }

    /// What rounding the picture's corners takes away, painted in the black it's on (rounding a
    /// playing video itself costs a second pass over every frame): four small pieces that stay as
    /// they are and are only seen or not, so there's no shape to work out on the way.
    private struct CornersOff: View {
        let picture: CGRect
        let radius: CGFloat

        var body: some View {
            if radius > 0.5 {
                let side = (radius * 1.6).rounded(.up)
                ZStack {
                    ForEach(0..<4) { corner in
                        let isRight = corner == 1 || corner == 2, isLow = corner > 1
                        CornerPiece(radius: radius)
                            .fill(.black)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(Double(corner) * 90))
                            .position(x: isRight ? picture.maxX - side / 2 + 1 : picture.minX + side / 2 - 1,
                                      y: isLow ? picture.maxY - side / 2 + 1 : picture.minY + side / 2 - 1)
                    }
                }
            }
        }
    }

    /// A square less the round corner at its top left (a point in, so no line of the picture's left).
    nonisolated private struct CornerPiece: Shape {
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            Path(rect).subtracting(Path(roundedRect: CGRect(x: 1, y: 1, width: rect.width * 4, height: rect.height * 4), cornerRadius: radius, style: .continuous))
        }
    }
}

/// Every episode, in the room the picture made for them. Pick one, or go back to the picture: the
/// button, a tap on the picture, or a swipe the way the list came from.
struct EpisodesOverlay: View {
    let model: PlayerModel
    let safe: EdgeInsets

    var body: some View {
        ZStack {
            BackToPicture(model: model)
            if model.hasEpisodeList, let layout = model.episodesLayout {
                EpisodesPanel(model: model, layout: layout, bottom: safe.bottom, trailing: safe.trailing)
                    .transition(.identity) // (it's made and taken away out of sight)
            }
        }
        .accessibilityAction(.escape) { model.closeEpisodes() }
        .onChange(of: model.isFailed) { _, failed in if failed { model.closeEpisodes() } } // (it says what went wrong)
    }
}

/// A tap beside the list. (Always there, and only sometimes to be touched: added as the list
/// opens, it alone took as long as a frame has.)
private struct BackToPicture: View {
    let model: PlayerModel

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .onTapGesture { model.closeEpisodes() }
            .gesture(ThrowAway(model: model))
            .allowsHitTesting(model.showsEpisodes)
            .accessibilityHidden(true)
    }
}

/// A swipe the way the list came from.
private struct ThrowAway: Gesture {
    let model: PlayerModel

    var body: some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            let thrown = model.episodesLayout?.isBeside == true ? value.predictedEndTranslation.width : value.predictedEndTranslation.height
            if thrown > 100 { model.closeEpisodes() }
        }
    }
}

/// The list with its title and buttons, off the edge of the screen until it's wanted. It comes and
/// goes as it is: one thing that moves, with nothing in it made, laid out or blurred on the way
/// (its buttons aren't glass for that reason, and there's only black behind them).
private struct EpisodesPanel: View {
    let model: PlayerModel
    let layout: EpisodesLayout
    let bottom: CGFloat
    let trailing: CGFloat
    @State private var jump: Int?

    var body: some View {
        ZStack {
            EpisodeList(model: model, axis: .vertical, margin: 20, bottom: bottom + 12, jump: $jump) { model.pickEpisode(at: $0) }
                .frame(width: layout.list.width, height: layout.list.height)
                .clipped() // (a list reaches on up under the clock when that comes back)
                .background(alignment: .bottomLeading) {
                    // all the way up beside the picture, and to the edge of the screen
                    EpisodeGlow(model: model, isBeside: layout.isBeside)
                        .frame(width: layout.list.width + (layout.isBeside ? trailing : 0),
                               height: layout.list.height + (layout.isBeside ? layout.list.minY : 0))
                }
                .position(x: layout.list.midX, y: layout.list.midY)
                .modifier(OffScreen(model: model, by: away))
                .modifier(WithinReach(model: model))
            Header(model: model, layout: layout, away: away, jump: $jump)
        }
    }

    /// How far off it waits.
    private var away: CGSize {
        layout.isBeside ? CGSize(width: layout.list.width + trailing, height: 0) : CGSize(width: 0, height: layout.list.height)
    }

    /// The title and the buttons, there only while the list is (they're quickly made, just before it
    /// moves): kept out of sight with it, they'd lie where the player's own Close button is.
    private struct Header: View {
        let model: PlayerModel
        let layout: EpisodesLayout
        let away: CGSize
        @Binding var jump: Int?

        var body: some View {
            if model.showsEpisodes || model.episodesAreLeaving {
                HStack(spacing: PlayerMetrics.gap) {
                    EpisodesTitle(model: model)
                    EpisodeJump(stops: EpisodeJump.stops(model.episodes), isGlass: false) { jump = $0 }
                    Button { model.closeEpisodes() } label: {
                        Label("Close Episodes", systemImage: layout.isBeside ? "chevron.right" : "chevron.down")
                            .labelStyle(ToolLabelStyle())
                            .background(.white.opacity(0.14), in: .circle)
                    }
                    .buttonStyle(PressedStyle())
                    .accessibilityIdentifier("player.episodes.close")
                }
                .contentShape(.rect)
                .gesture(ThrowAway(model: model))
                .frame(width: layout.header.width, height: layout.header.height)
                .position(x: layout.header.midX, y: layout.header.midY)
                .modifier(OffScreen(model: model, by: layout.isBeside ? away : .zero, fades: !layout.isBeside))
                .transition(.identity)
            }
        }
    }

    /// Only as it's drawn (see `MakesRoomForEpisodes`): a list that knows it's moved works out its
    /// edges again at every step. A view of its own, so opening redraws this and not the list.
    private struct OffScreen: ViewModifier {
        let model: PlayerModel
        let by: CGSize
        var fades = false

        func body(content: Content) -> some View {
            let isIn = model.episodesAreIn
            content
                .modifier(Shifted(by: isIn ? .zero : by).ignoredByLayout())
                .opacity(fades && !isIn ? 0 : 1)
        }
    }

    nonisolated private struct Shifted: GeometryEffect {
        var by: CGSize

        var animatableData: CGSize.AnimatableData {
            get { by.animatableData }
            set { by.animatableData = newValue }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: by.width, y: by.height))
        }
    }

    /// Out of sight, it isn't there: not to touch, nor for VoiceOver.
    private struct WithinReach: ViewModifier {
        let model: PlayerModel

        func body(content: Content) -> some View {
            content
                .allowsHitTesting(model.showsEpisodes)
                .accessibilityHidden(!model.showsEpisodes)
        }
    }
}

/// "Episodes", and of which show.
struct EpisodesTitle: View {
    let model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Episodes").font(.title3.weight(.bold)).foregroundStyle(.white)
            Text(model.anime.title).font(.footnote).foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The light of the episode that's playing, behind its list: its still's colours, brightest by the
/// picture and gone into the black away from it. One small picture and two plain gradients: the
/// video goes on beside it and rows scroll over it, so it's drawn again every frame.
struct EpisodeGlow: View {
    let model: PlayerModel
    var isBeside = false

    var body: some View {
        SoftImage(url: model.episode.thumbnail ?? model.anime.poster)
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.58), location: 0), .init(color: .black.opacity(0.85), location: 0.55), .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                // beside the picture: no edge down the middle of the screen
                if isBeside { LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: UnitPoint(x: 0.3, y: 0.5)) }
            }
            .background(.black)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - The list

/// The episodes down a column or along a row, from the one that's playing.
struct EpisodeList: View {
    let model: PlayerModel
    let axis: Axis
    /// From the sides to the pictures.
    let margin: CGFloat
    var bottom: CGFloat = 0
    /// An episode (its place in the list) to go to.
    @Binding var jump: Int?
    /// Picked: another one, or the one that's playing.
    let onPick: (Int) -> Void
    @State private var width: CGFloat = 400

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(axis == .vertical ? .vertical : .horizontal) {
                // lazy: a long runner has over a thousand of these
                let episodes = ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                    Button {
                        onPick(offset)
                    } label: {
                        if axis == .vertical {
                            PlayerEpisodeRow(model: model, episode: episode, isCurrent: offset == model.index, isRoomy: width >= 400)
                        } else {
                            PlayerEpisodeCard(model: model, episode: episode, isCurrent: offset == model.index)
                        }
                    }
                    .buttonStyle(PressedStyle())
                }
                if axis == .vertical {
                    LazyVStack(alignment: .leading, spacing: 2) { episodes }
                        .padding(.horizontal, margin - PlayerEpisodeRow.inset) // (its picture's on the margin)
                } else {
                    LazyHStack(alignment: .top, spacing: 14) { episodes }
                        .padding(.horizontal, margin)
                }
            }
            .contentMargins(.top, axis == .vertical ? 8 : 0, for: .scrollContent)
            .contentMargins(.bottom, axis == .vertical ? bottom : 0, for: .scrollContent)
            .scrollIndicators(.never)
            .scrollClipDisabled(axis == .horizontal)
            .overlay(alignment: .bottom) {
                // rows go into the black at the foot instead of being cut (black over them: fading
                // the rows themselves means drawing the whole list twice)
                if axis == .vertical {
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 36).allowsHitTesting(false)
                }
            }
            .background { KeepsPlace(model: model) { reader.scrollTo(model.episode.listID, anchor: anchor) } }
            .onChange(of: jump) { _, offset in
                guard let offset, model.episodes.indices.contains(offset) else { return }
                jump = nil
                withAnimation(.smooth(duration: 0.35)) { reader.scrollTo(model.episodes[offset].listID, anchor: anchor) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = $0 }
    }

    /// The one that's playing first, and what comes after it: that's what you came for.
    private var anchor: UnitPoint { axis == .vertical ? .top : .leading }
}

/// A list at the episode that's playing: from the start, as another begins, and again once the
/// list is out of sight (never while it's on its way there).
private struct KeepsPlace: View {
    let model: PlayerModel
    let go: () -> Void
    /// The episode it's at.
    @State private var place: Int?

    private var isSeen: Bool { model.episodesAreIn || !model.controlsOverlaid }

    var body: some View {
        Color.clear
            .onAppear { go(); place = model.index }
            .onChange(of: model.index) { _, index in
                guard isSeen else { return }
                withAnimation { go() }
                place = index
            }
            .onChange(of: isSeen) { _, seen in
                if seen, place != model.index { go(); place = model.index }
            }
            .task(id: isSeen ? nil : model.index) {
                guard !isSeen else { return }
                try? await Task.sleep(for: .seconds(0.7))
                guard !Task.isCancelled, !isSeen else { return }
                go()
                place = model.index
            }
    }
}

/// "Go to 601–700": for shows with more episodes than anyone wants to scroll through.
struct EpisodeJump: View {
    struct Stop: Identifiable {
        let id: Int
        let title: String
    }

    let stops: [Stop]
    var isGlass = true
    let go: (Int) -> Void

    /// Every 25, 50 or 100 episodes; none for a season or two.
    static func stops(_ episodes: [Episode]) -> [Stop] {
        guard episodes.count > 40 else { return [] }
        let step = episodes.count > 300 ? 100 : episodes.count > 100 ? 50 : 25
        return stride(from: 0, to: episodes.count, by: step).map { first in
            let last = min(first + step, episodes.count) - 1
            let from = episodes[first].number, to = episodes[last].number
            return Stop(id: first, title: from == to ? from : "\(from)–\(to)")
        }
    }

    var body: some View {
        if !stops.isEmpty {
            Menu {
                ForEach(stops) { stop in Button(stop.title) { go(stop.id) } }
            } label: {
                HStack(spacing: 5) {
                    Text("Go to").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 16)
                .frame(height: PlayerMetrics.button)
                .contentShape(.capsule)
                .modifier(ButtonGround(isGlass: isGlass))
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Go to Episode")
        }
    }
}

/// Glass, or on black a plain light shape (glass that isn't seen is still there to draw).
private struct ButtonGround: ViewModifier {
    let isGlass: Bool

    func body(content: Content) -> some View {
        if isGlass {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.white.opacity(0.14), in: .capsule)
        }
    }
}

// MARK: - An episode

/// What a list says about an episode, the same in all of them.
struct EpisodeLines {
    let title: String
    let meta: String?
    let isWatched: Bool

    init(_ episode: Episode, progress: EpisodeProgress?, isCurrent: Bool) {
        title = episode.title.map { "\(episode.number). \($0)" } ?? "Episode \(episode.number)"
        isWatched = progress?.isFinished == true && !isCurrent
        let left = progress.flatMap { $0.fraction > 0.02 && !$0.isFinished ? max(Int((($0.duration - $0.position) / 60).rounded()), 1) : nil }
        let length = left.map { "\($0) min left" } ?? episode.runtime.map { "\($0) min" }
        meta = isCurrent ? ["Now Playing", left == nil ? nil : length].compactMap { $0 }.joined(separator: " · ")
            : isWatched ? "Watched" : length
    }
}

/// An episode down the player's lists: its still, then its number and name, how long it is or how
/// much is left, and what it's about where there's room.
struct PlayerEpisodeRow: View {
    static let inset: CGFloat = 8
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    /// Room for what it's about.
    var isRoomy = false
    @Environment(HistoryStore.self) private var history

    var body: some View {
        let progress = history.progress(for: model.anime, episode: episode)
        let lines = EpisodeLines(episode, progress: progress, isCurrent: isCurrent)
        let still = isRoomy ? CGSize(width: 152, height: 85.5) : CGSize(width: 136, height: 76.5)
        HStack(spacing: 14) {
            MarkedStill(model: model, episode: episode, isCurrent: isCurrent, progress: progress)
                .frame(width: still.width, height: still.height)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(lines.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(lines.isWatched ? 0.6 : 1))
                    .lineLimit(2)
                    .layoutPriority(2)
                EpisodeMeta(lines: lines, isCurrent: isCurrent)
                    .layoutPriority(1)
                if isRoomy, let overview = episode.overview {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: still.height, alignment: .leading)
        }
        .padding(Self.inset)
        .background {
            if isCurrent { RoundedRectangle(cornerRadius: 12 + Self.inset, style: .continuous).fill(.white.opacity(0.12)) }
        }
        .contentShape(.rect)
        .modifier(EpisodeSpoken(episode: episode, lines: lines, isCurrent: isCurrent))
    }
}

/// The same along a row, under its still.
struct PlayerEpisodeCard: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    @Environment(HistoryStore.self) private var history

    var body: some View {
        let progress = history.progress(for: model.anime, episode: episode)
        let lines = EpisodeLines(episode, progress: progress, isCurrent: isCurrent)
        VStack(alignment: .leading, spacing: 3) {
            MarkedStill(model: model, episode: episode, isCurrent: isCurrent, progress: progress)
                .frame(width: 168, height: 94.5)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    if isCurrent { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white, lineWidth: 2) }
                }
                .padding(.bottom, 4)
            Text(lines.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(lines.isWatched ? 0.6 : 1))
                .lineLimit(1)
            EpisodeMeta(lines: lines, isCurrent: isCurrent)
        }
        .frame(width: 168, alignment: .leading)
        .contentShape(.rect)
        .modifier(EpisodeSpoken(episode: episode, lines: lines, isCurrent: isCurrent))
    }
}

private struct EpisodeMeta: View {
    let lines: EpisodeLines
    let isCurrent: Bool

    var body: some View {
        if let meta = lines.meta {
            HStack(spacing: 4) {
                if lines.isWatched { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                Text(meta).font(.caption.weight(isCurrent ? .semibold : .medium).monospacedDigit())
            }
            .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.6)))
            .lineLimit(1)
        }
    }
}

private struct EpisodeSpoken: ViewModifier {
    let episode: Episode
    let lines: EpisodeLines
    let isCurrent: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Episode \(episode.number)" + (episode.title.map { ", \($0)" } ?? ""))
            .accessibilityValue(lines.meta ?? "")
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// An episode's still with how far you got along its foot, and a mark on the one that's playing.
private struct MarkedStill: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    let progress: EpisodeProgress?

    var body: some View {
        EpisodeStill(episode: episode, fallback: model.anime.poster)
            .overlay {
                if isCurrent {
                    Color.black.opacity(0.25)
                    NowPlayingBars(model: model)
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.6), in: .circle)
                } else if progress?.isFinished == true {
                    Color.black.opacity(0.45) // seen: it steps back
                }
            }
            .overlay(alignment: .bottom) {
                if let progress, progress.fraction > 0.02, !progress.isFinished {
                    ProgressLine(fraction: progress.fraction).padding(8)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
    }
}

/// The bars that move on the episode that's playing (still while it's paused, and out of sight).
private struct NowPlayingBars: View {
    let model: PlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Bars(isMoving: model.isPlaying && !reduceMotion && (model.episodesAreIn || !model.controlsOverlaid))
            .accessibilityHidden(true)
    }

    /// Core Animation moves them, once told: a symbol's own effect is drawn again by the app for
    /// every frame, over a playing video.
    #if os(macOS)
    private struct Bars: NSViewRepresentable {
        let isMoving: Bool

        func makeNSView(context: Context) -> BarsView { BarsView() }
        func updateNSView(_ view: BarsView, context: Context) { view.isMoving = isMoving }
    }
    #else
    private struct Bars: UIViewRepresentable {
        let isMoving: Bool

        func makeUIView(context: Context) -> BarsView { BarsView() }
        func updateUIView(_ view: BarsView, context: Context) { view.isMoving = isMoving }
    }
    #endif

    private final class BarsView: PlatformView {
        private static let rest: [CGFloat] = [0.42, 0.85, 0.6, 0.34]
        private let bars = BarsView.rest.map { _ in CALayer() }
        var isMoving = false { didSet { if isMoving != oldValue { move() } } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            #if os(macOS)
            wantsLayer = true
            let layer = layer!
            #else
            isUserInteractionEnabled = false
            #endif
            for (bar, rest) in zip(bars, Self.rest) {
                bar.backgroundColor = CGColor(gray: 1, alpha: 1)
                bar.bounds = CGRect(x: 0, y: 0, width: 3, height: 18)
                bar.cornerRadius = 1.5
                bar.transform = CATransform3DMakeScale(1, rest, 1)
                layer.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

        #if os(macOS)
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            place()
        }
        #else
        override func layoutSubviews() {
            super.layoutSubviews()
            place()
        }
        #endif

        private func place() {
            for (index, bar) in bars.enumerated() {
                bar.position = CGPoint(x: bounds.midX + (CGFloat(index) - 1.5) * 5.5, y: bounds.midY)
            }
        }

        private func move() {
            for (index, bar) in bars.enumerated() {
                guard isMoving else { bar.removeAnimation(forKey: "playing"); continue }
                let rest = Self.rest[index], dance = CAKeyframeAnimation(keyPath: "transform.scale.y")
                dance.values = [rest, 0.95 - rest * 0.3, 0.3 + rest * 0.3, 1, rest]
                dance.duration = 1.1 + Double(index % 3) * 0.17
                dance.calculationMode = .cubic
                dance.repeatCount = .infinity
                dance.isRemovedOnCompletion = false // (it goes on after you've been elsewhere)
                bar.add(dance, forKey: "playing")
            }
        }
    }
}
