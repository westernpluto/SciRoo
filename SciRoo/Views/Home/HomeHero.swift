#if os(iOS)
import SwiftUI

/// The top of Home: what's trending, one show at a time, its art from edge to edge up to the top of
/// the screen, with its logo, what it is, and Play. Swiping dissolves one picture into the next.
/// Unfolded, its words are on the page to the left of the hinge and the others to pick from are on
/// the right.
struct HomeHero: View {
    let items: [SpotlightItem]
    /// From the top of the screen.
    let height: CGFloat
    /// How far the page's own top is below that.
    let top: CGFloat
    @State private var travel = HeroTravel()
    @State private var page: SpotlightItem.ID?
    @Environment(\.screenShape) private var shape

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, spotlight in
                    HeroPage(spotlight: spotlight, index: index, travel: travel)
                        .frame(height: height - top)
                        .containerRelativeFrame(.horizontal, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { travel.page = $0 }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("home.hero")
        .onScrollGeometryChange(for: CGFloat.self) { ($0.contentOffset.x + $0.contentInsets.leading).settled } action: { travel.offset = $1 }
        .overlay(alignment: .bottomTrailing) {
            Group {
                if shape.isSpread {
                    HeroPicks(items: items, travel: travel) { id in withAnimation(.smooth(duration: 0.5)) { page = id } }
                } else {
                    HeroDots(count: items.count, travel: travel).frame(height: HeroPage.button)
                }
            }
            .padding(.trailing, RowFit.margin)
            .padding(.bottom, HeroPage.foot)
        }
        .background(alignment: .bottom) {
            HeroArt(items: items, travel: travel)
                .frame(height: height)
                // pulled down, the picture grows to the top of the screen rather than leaving it
                .visualEffect { content, proxy in
                    let pulled = max(proxy.frame(in: .scrollView(axis: .vertical)).minY, 0)
                    return content.scaleEffect(1 + pulled / max(proxy.size.height, 1), anchor: .bottom)
                }
                .ignoresSafeArea(.container, edges: .horizontal) // and under a bar at the side
        }
        .environment(\.colorScheme, .dark) // (on a picture, whatever the page is)
    }
}

/// How many shows along the hero is, between them while it's swiped (only what follows the
/// finger reads it).
@Observable
final class HeroTravel {
    /// How far it's been scrolled, and how wide one show is (as laid out: worked out from the
    /// screen and its edges it came to a little less, and each show further along was fainter).
    var offset: CGFloat = 0
    var page: CGFloat = 0

    var place: CGFloat {
        guard page > 0 else { return 0 }
        let place = offset / page, near = place.rounded()
        return abs(place - near) < 0.004 ? near : place // (at rest, exactly there)
    }
}

private struct HeroArt: View {
    /// How far a picture moves on its way in or out.
    private static let drift: CGFloat = 36
    let items: [SpotlightItem]
    let travel: HeroTravel
    @Environment(\.screenShape) private var shape

    var body: some View {
        let place = min(max(travel.place, 0), CGFloat(max(items.count - 1, 0)))
        ZStack {
            Color(white: 0.1)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, spotlight in
                let away = CGFloat(index) - place
                if abs(away) < 1.5 { // (the ones either side ready before they're swiped to)
                    HeroPicture(spotlight: spotlight)
                        .padding(.horizontal, -Self.drift) // (wider than the screen: no edge shows as it drifts)
                        .offset(x: away * Self.drift)
                        .opacity(away <= 0 ? (away > -1 ? 1 : 0) : max(1 - away, 0)) // the next one comes in over this one
                }
            }
        }
        .clipped()
        .overlay {
            // dark only where the words are: the rest is the picture
            LinearGradient(stops: [.init(color: .black.opacity(0.22), location: 0), .init(color: .clear, location: 0.18), .init(color: .clear, location: 0.36),
                                   .init(color: .black.opacity(0.5), location: 0.7), .init(color: .black.opacity(0.84), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if shape.isWide {
                EllipticalGradient(colors: [.black.opacity(0.55), .clear], center: .bottomLeading, startRadiusFraction: 0.1, endRadiusFraction: 0.8)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct HeroPicture: View {
    let spotlight: SpotlightItem
    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true
    @Environment(\.screenShape) private var shape

    /// The series' TheTVDB background; without one, the poster (tall, as the space is) or, across a
    /// wide screen, AniList's banner. Nothing while the background's being looked up.
    private var art: URL? {
        let anime = spotlight.item.anime
        if seriesCovers {
            if let fanart = SeriesPosterStore.shared.fanart(for: anime) { return fanart }
            if SeriesPosterStore.shared.isWaiting(for: anime) { return nil }
        }
        return shape.isWide ? spotlight.banner ?? anime.poster : anime.poster ?? spotlight.banner
    }

    var body: some View {
        Color.clear
            .overlay(alignment: .top) { // (faces are in its upper part)
                if let art { RemoteImage(url: art) { Color.clear } failure: { Color.clear } }
            }
            .clipped()
            .accessibilityHidden(true)
            .animation(.easeOut(duration: 0.3), value: art)
            .task(id: spotlight.item.anime.title) {
                if seriesCovers { SeriesPosterStore.shared.request(spotlight.item.anime) }
            }
    }
}

/// A show's logo, what it is, and Play, at the foot of its art. Touched anywhere else it opens the
/// show's page.
private struct HeroPage: View {
    /// The buttons' height, and the room under them.
    static let button: CGFloat = 40
    static let foot: CGFloat = 18

    let spotlight: SpotlightItem
    let index: Int
    let travel: HeroTravel
    @Environment(\.screenShape) private var shape
    @Environment(HistoryStore.self) private var history
    @Environment(PlayerPresenter.self) private var presenter: PlayerPresenter?
    @Environment(QuickPlay.self) private var quickPlay: QuickPlay?

    private var anime: Anime { spotlight.item.anime }
    /// The series, not the season ("Black Clover", not "… Season 2").
    private var title: String { SeriesFolding.seriesTitle(anime.title) }
    private var facts: String { [spotlight.item.caption, spotlight.aired].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: BrowseRoute.anime(anime)) { Color.clear.contentShape(.rect) }
                .buttonStyle(.plain)
                .contextMenu { OpenInNewWindowButton(anime: anime) }
                .accessibilityLabel(title)
                .accessibilityValue("Number \(index + 1) trending, \(facts)")
                .accessibilityIdentifier("spotlight")
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    ShowLogo(url: SeriesPosterStore.shared.logo(for: anime), title: title,
                             room: shape.isWide ? CGSize(width: 330, height: 104) : CGSize(width: 250, height: 92), textSize: shape.isWide ? 34 : 28)
                    Text("\(Text("#\(index + 1) Trending").foregroundStyle(.tint).fontWeight(.bold))  \(Text(facts))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                    if shape.isWide, let synopsis = spotlight.synopsis {
                        Text(synopsis)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)
                            .frame(maxWidth: shape.isSpread ? 425 : 520, alignment: .leading) // (short of the hinge)
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                buttons
            }
            .padding(.horizontal, RowFit.margin)
            .padding(.bottom, Self.foot)
        }
        .opacity(max(1 - abs(CGFloat(index) - travel.place) * 1.7, 0)) // one show's words at a time
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if let presenter, let quickPlay {
                Button { quickPlay.play(anime, history: history, in: presenter) } label: {
                    HStack(spacing: 7) {
                        if quickPlay.opening == anime.id { ProgressView().controlSize(.small).tint(.black) } else { Image(systemName: "play.fill") }
                        Text(history.entry(for: anime) == nil ? "Play" : "Resume")
                    }
                    .frame(minWidth: 72)
                    .foregroundStyle(.black)
                    .modifier(HeroButton(ground: .white))
                }
                .accessibilityLabel("Play \(title)")
                .accessibilityIdentifier("spotlight.play")
            }
            NavigationLink(value: BrowseRoute.anime(anime)) {
                Text("Details").foregroundStyle(.white).modifier(HeroButton(ground: .white.opacity(0.22)))
            }
            .accessibilityLabel("Details of \(title)")
        }
        .buttonStyle(PressedStyle())
    }

    private struct HeroButton: ViewModifier {
        let ground: Color

        func body(content: Content) -> some View {
            content
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 18)
                .frame(height: HeroPage.button)
                .background(ground, in: .capsule)
                .contentShape(.capsule)
        }
    }
}

/// All of them, small, on the page beside the words: the one that's showing ringed.
private struct HeroPicks: View {
    let items: [SpotlightItem]
    let travel: HeroTravel
    let pick: (SpotlightItem.ID) -> Void

    var body: some View {
        let current = Int(travel.place.rounded()), store = SeriesPosterStore.shared
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(108), spacing: 10), count: 3), spacing: 10) {
            ForEach(Array(items.prefix(6).enumerated()), id: \.element.id) { index, item in
                let title = SeriesFolding.seriesTitle(item.item.anime.title), isCurrent = index == current
                Button { pick(item.id) } label: {
                    RemoteImage(url: (store.fanart(for: item.item.anime) ?? item.banner).map(SeriesPosters.thumbnail)) { Color.white.opacity(0.1) } failure: { Color.white.opacity(0.1) }
                        .frame(width: 108, height: 61)
                        .overlay { Color.black.opacity(isCurrent ? 0 : 0.28) }
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(isCurrent ? 1 : 0.25), lineWidth: isCurrent ? 2.5 : 1) }
                        .contentShape(.rect(cornerRadius: 10))
                }
                .buttonStyle(PressedStyle())
                .accessibilityLabel(title)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .frame(width: 344)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
        .animation(.easeOut(duration: 0.2), value: current)
    }
}

private struct HeroDots: View {
    let count: Int
    let travel: HeroTravel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                let near = max(1 - abs(CGFloat(index) - travel.place), 0)
                Capsule()
                    .fill(.white.opacity(0.4 + 0.6 * near))
                    .frame(width: 6 + 12 * near, height: 6)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 3)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Continue Watching: the very episode, its still with how much is left on it.
struct ResumeCard: View {
    let entry: HistoryEntry
    /// Fixed along a row; nil to fill a grid's cell.
    var width: CGFloat?
    /// The one on a page: its words to match.
    var isLarge = false
    @Environment(HistoryStore.self) private var history
    @State private var guide: EpisodeGuide.Guide?

    /// The episode to go on with: the one left off, or the one after it once that's been seen.
    static func next(of entry: HistoryEntry, in guide: EpisodeGuide.Guide?, history: HistoryStore) -> (number: String, info: EpisodeGuide.Entry?, progress: EpisodeProgress?) {
        let progress = history.progress(for: entry.anime, episode: Episode(id: "", number: entry.lastEpisode))
        let last = Int(entry.lastEpisode)
        if progress?.isFinished == true, let last,
           let after = guide?.aired(by: EpisodeGuide.today).first(where: { $0.number == last + 1 }) {
            return (String(after.number), after, nil)
        }
        return (entry.lastEpisode, guide?.entries.first { $0.number == last }, progress)
    }

    var body: some View {
        let next = Self.next(of: entry, in: guide, history: history)
        let minutes = next.progress.flatMap { $0.fraction > 0.02 && !$0.isFinished ? max(Int((($0.duration - $0.position) / 60).rounded()), 1) : nil }
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(url: next.info?.image ?? SeriesPosterStore.shared.fanart(for: entry.anime) ?? entry.anime.poster) {
                Rectangle().fill(.fill.tertiary)
            } failure: {
                MonogramArtwork(title: entry.anime.title)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                    if let progress = next.progress, let minutes {
                        ProgressLine(fraction: progress.fraction)
                        Text("\(minutes) min").font(.caption.weight(.semibold).monospacedDigit())
                    } else {
                        Text(next.progress?.isFinished == true ? "Watched" : "Episode \(next.number)").font(.caption.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.bottom, 11)
                .padding(.top, 34)
                .background { LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom) }
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .modifier(ArtEdge(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.anime.title).font(isLarge ? .title2.bold() : .subheadline.weight(.semibold))
                Text(["Episode \(next.number)", next.info?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(isLarge ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.anime.title), episode \(next.number)")
        .accessibilityValue(minutes.map { "\($0) minutes left" } ?? "")
        .accessibilityAddTraits(.isButton)
        .task(id: entry.anime.id) {
            SeriesPosterStore.shared.request(entry.anime)
            guard let id = entry.anime.malID ?? MALIDMemo.shared.malID(for: entry.anime.id) else { return }
            guide = await EpisodeGuide.guide(malID: id)
        }
    }
}
#endif
