#if os(iOS)
import SwiftUI

/// The top of Home: what's trending, one show at a time, its art across the whole top of the
/// screen and dissolving into the page. Swiping dissolves one picture into the next.
struct HomeHero: View {
    let items: [SpotlightItem]
    /// Of the part under the bars.
    let height: CGFloat
    @State private var travel = HeroTravel()
    @State private var page: SpotlightItem.ID?

    /// How far the art reaches up, under the bars.
    static let rise: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, spotlight in
                        NavigationLink(value: BrowseRoute.anime(spotlight.item.anime)) {
                            HeroCaption(spotlight: spotlight, index: index, travel: travel)
                                .frame(height: height, alignment: .bottomLeading)
                                .containerRelativeFrame(.horizontal, alignment: .leading)
                                .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { travel.page = $0 }
                                .contentShape(.rect)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu { OpenInNewWindowButton(anime: spotlight.item.anime) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("home.hero")
            .onScrollGeometryChange(for: CGFloat.self) { ($0.contentOffset.x + $0.contentInsets.leading).settled } action: { travel.offset = $1 }
            HeroDots(count: items.count, travel: travel)
                .padding(.horizontal, 20)
        }
        .background(alignment: .top) {
            HeroArt(items: items, travel: travel, height: height + Self.rise)
                .padding(.top, -Self.rise)
                .ignoresSafeArea(.container, edges: .horizontal) // and under a bar at the side
        }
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
    let height: CGFloat

    var body: some View {
        let place = min(max(travel.place, 0), CGFloat(max(items.count - 1, 0)))
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, spotlight in
                let away = CGFloat(index) - place
                if abs(away) < 1.5 { // (the ones either side ready before they're swiped to)
                    HeroPicture(spotlight: spotlight, height: height)
                        .padding(.horizontal, -Self.drift) // (wider than the screen: no edge shows as it drifts)
                        .offset(x: away * Self.drift)
                        .opacity(away <= 0 ? (away > -1 ? 1 : 0) : max(1 - away, 0)) // the next one comes in over this one
                }
            }
        }
        .overlay { HeroHaze() }
        .allowsHitTesting(false)
    }
}

/// The page coming up over the foot of the art, most where the words are, so they read on any
/// picture.
private struct HeroHaze: View {
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        let page = Color(.systemBackground)
        ZStack {
            LinearGradient(stops: [.init(color: page.opacity(0), location: 0.42), .init(color: page.opacity(0.5), location: 0.66),
                                   .init(color: page.opacity(0.86), location: 0.82), .init(color: page, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if isWide {
                // (one plain gradient from the corner the words are in)
                EllipticalGradient(colors: [page.opacity(0.8), page.opacity(0)], center: .bottomLeading, startRadiusFraction: 0.1, endRadiusFraction: 0.75)
            }
        }
    }
}

private struct HeroPicture: View {
    let spotlight: SpotlightItem
    let height: CGFloat
    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true
    @Environment(\.isWideLayout) private var isWide

    /// The series' TheTVDB background; without one, the poster (tall, as the space is) or, across a
    /// wide screen, AniList's banner. Nothing while the background's being looked up.
    private var art: URL? {
        let anime = spotlight.item.anime
        if seriesCovers {
            if let fanart = SeriesPosterStore.shared.fanart(for: anime) { return fanart }
            if SeriesPosterStore.shared.isWaiting(for: anime) { return nil }
        }
        return isWide ? spotlight.banner ?? anime.poster : anime.poster ?? spotlight.banner
    }

    var body: some View {
        Group {
            if let art { HeroBackdrop(url: art, height: height) } else { Color.clear.frame(height: height) }
        }
        .animation(.easeOut(duration: 0.3), value: art)
        .task(id: spotlight.item.anime.title) {
            if seriesCovers { SeriesPosterStore.shared.request(spotlight.item.anime) }
        }
    }
}

/// The show's name and a line about it, at the foot of its art.
private struct HeroCaption: View {
    let spotlight: SpotlightItem
    let index: Int
    let travel: HeroTravel
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("#\(index + 1) Trending")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.tint)
            // the series, not the season ("Black Clover", not "… Season 2")
            Text(SeriesFolding.seriesTitle(spotlight.item.anime.title))
                .font(.system(isWide ? .largeTitle : .title, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text([spotlight.item.caption, spotlight.aired].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if isWide, let synopsis = spotlight.synopsis {
                Text(synopsis)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: 560, alignment: .leading)
            }
        }
        .multilineTextAlignment(.leading)
        // (on whatever the art is: a little of the page around the words)
        .shadow(color: Color(.systemBackground).opacity(0.8), radius: 8)
        .padding(.horizontal, 20)
        .opacity(max(1 - abs(CGFloat(index) - travel.place) * 1.7, 0)) // one show's words at a time
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("spotlight")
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
                    .fill(.primary.opacity(0.18 + 0.72 * near))
                    .frame(width: 6 + 14 * near, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Continue Watching: the very episode, its still with how much is left on it.
struct ResumeCard: View {
    let entry: HistoryEntry
    /// Fixed along a row; nil to fill a grid's cell.
    var width: CGFloat?
    @Environment(HistoryStore.self) private var history
    @State private var guide: EpisodeGuide.Guide?

    /// The episode to go on with: the one left off, or the one after it once that's been seen.
    private var next: (number: String, info: EpisodeGuide.Entry?, progress: EpisodeProgress?) {
        let progress = history.progress(for: entry.anime, episode: Episode(id: "", number: entry.lastEpisode))
        let last = Int(entry.lastEpisode)
        if progress?.isFinished == true, let last,
           let after = guide?.aired(by: EpisodeGuide.today).first(where: { $0.number == last + 1 }) {
            return (String(after.number), after, nil)
        }
        return (entry.lastEpisode, guide?.entries.first { $0.number == last }, progress)
    }

    var body: some View {
        let next = next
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
                Text(entry.anime.title).font(.subheadline.weight(.semibold))
                Text(["Episode \(next.number)", next.info?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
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
