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
        let place = model.showsEpisodes ? model.episodesLayout : nil
        let scale = place.map { picture.width > 0 ? $0.picture.width / picture.width : 1 } ?? 1
        content
            .overlay {
                CornersOff(picture: picture, radius: (place?.corner ?? 0) / scale)
                    .fill(.black, style: FillStyle(eoFill: true))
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

    /// What rounding the picture's corners takes away, to paint in the black it's on (rounding a
    /// playing video itself costs a second pass over every frame).
    nonisolated private struct CornersOff: Shape {
        var picture: CGRect
        var radius: CGFloat

        var animatableData: CGFloat {
            get { radius }
            set { radius = newValue }
        }

        func path(in rect: CGRect) -> Path {
            guard radius > 0.5 else { return Path() }
            var path = Path(picture.insetBy(dx: -1, dy: -1))
            path.addRoundedRect(in: picture, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
            return path
        }
    }
}

/// Every episode, in the room the picture made for them. Pick one, or go back to the picture: the
/// button, a tap on the picture, or a swipe the way the list came from.
struct EpisodesOverlay: View {
    let model: PlayerModel
    let safe: EdgeInsets
    @State private var jump: Int?

    var body: some View {
        ZStack {
            if model.showsEpisodes, let layout = model.episodesLayout {
                let arrival = AnyTransition.move(edge: layout.isBeside ? .trailing : .bottom).combined(with: .opacity)
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { model.closeEpisodes() }
                    .gesture(swipe(layout))
                    .accessibilityHidden(true)
                HStack(spacing: PlayerMetrics.gap) {
                    EpisodesTitle(model: model)
                    EpisodeJump(stops: EpisodeJump.stops(model.episodes)) { jump = $0 }
                    Button { model.closeEpisodes() } label: {
                        Label("Close Episodes", systemImage: layout.isBeside ? "chevron.right" : "chevron.down")
                            .labelStyle(ToolLabelStyle())
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("player.episodes.close")
                }
                .contentShape(.rect)
                .gesture(swipe(layout))
                .frame(width: layout.header.width, height: layout.header.height)
                .position(x: layout.header.midX, y: layout.header.midY)
                .transition(layout.isBeside ? arrival : .opacity)
                .zIndex(1) // (the list comes up under it)
                EpisodeList(model: model, axis: .vertical, margin: 20, bottom: safe.bottom + 12, jump: $jump) { model.closeEpisodes(showingControls: false) }
                    .frame(width: layout.list.width, height: layout.list.height)
                    .background(alignment: .bottomLeading) {
                        // all the way up beside the picture, and to the edge of the screen
                        EpisodeGlow(model: model, isBeside: layout.isBeside)
                            .frame(width: layout.list.width + (layout.isBeside ? safe.trailing : 0),
                                   height: layout.list.height + (layout.isBeside ? layout.list.minY : 0))
                    }
                    .position(x: layout.list.midX, y: layout.list.midY)
                    .transition(arrival)
            }
        }
        .accessibilityAction(.escape) { model.closeEpisodes() }
        .onChange(of: model.isFailed) { _, failed in if failed { model.closeEpisodes() } } // (it says what went wrong)
    }

    private func swipe(_ layout: EpisodesLayout) -> some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            let thrown = layout.isBeside ? value.predictedEndTranslation.width : value.predictedEndTranslation.height
            if thrown > 100 { model.closeEpisodes() }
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

/// The light of the episode that's playing, behind its list: its still, blurred until only the
/// colours are left, brightest by the picture and gone into the black away from it.
struct EpisodeGlow: View {
    let model: PlayerModel
    var isBeside = false

    var body: some View {
        RemoteImage(url: model.episode.thumbnail ?? model.anime.poster) { Color.clear } failure: { Color.clear }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .blur(radius: 50, opaque: true)
            .saturation(1.35)
            .opacity(0.42)
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.35), location: 0.55), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .mask {
                // beside the picture: no edge down the middle of the screen
                LinearGradient(colors: [isBeside ? .clear : .black, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.3, y: 0.5))
            }
            .background(.black)
            .animation(.easeInOut(duration: 0.5), value: model.index)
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
    var onPick: () -> Void = {}
    @State private var width: CGFloat = 400

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(axis == .vertical ? .vertical : .horizontal) {
                // lazy: a long runner has over a thousand of these
                let episodes = ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                    Button {
                        if offset != model.index { model.play(at: offset) }
                        onPick()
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
            .scrollIndicators(.hidden)
            .scrollClipDisabled(axis == .horizontal)
            .mask { ListEdges(isOn: axis == .vertical) }
            .onAppear { reader.scrollTo(model.episode.listID, anchor: anchor) }
            .onChange(of: model.index) { _, _ in
                withAnimation { reader.scrollTo(model.episode.listID, anchor: anchor) }
            }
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

/// Rows fade out at the list's edges instead of being cut.
private struct ListEdges: View {
    let isOn: Bool

    var body: some View {
        if isOn {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 6)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
            }
        } else {
            Color.black.padding(-60) // (a row of cards runs off the sides)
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
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Go to Episode")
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
                    Image(systemName: "waveform")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: model.isPlaying)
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
