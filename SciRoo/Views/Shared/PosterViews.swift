import SwiftUI

/// Cover art from the listing, or the generated monogram when there's none (or it fails to load).
/// It fills whatever frame it's given; callers set the size or aspect ratio.
struct PosterImage: View {
    let anime: Anime
    /// A different image of the same show (the spotlight banner, a season's own on its page).
    var url: URL?
    var cornerRadius: CGFloat = 10

    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true
    @Environment(\.displayScale) private var displayScale
    @State private var width: CGFloat = 0

    /// Listed, a show is shown by its series' database art (TheTVDB's poster, else AniList's
    /// cover; the same for each season of it), looked up when it first appears. While that's
    /// being looked up, a placeholder (one picture fading in, not the site's and then the
    /// series'); the site's own poster only if there's none, it's slow, or Series Covers is off.
    private var shown: URL? {
        if let url { return url }
        guard seriesCovers else { return anime.poster }
        if let poster = SeriesPosterStore.shared.poster(for: anime) {
            // TheTVDB's 340-pixel version where that's enough
            return width * displayScale <= 360 ? SeriesPosters.thumbnail(poster) : poster
        }
        return waiting ? nil : anime.poster
    }

    private var waiting: Bool {
        url == nil && seriesCovers && SeriesPosterStore.shared.isWaiting(for: anime)
    }

    var body: some View {
        Group {
            if waiting {
                Rectangle().fill(.fill.tertiary)
            } else {
                // downsampled to the size shown, cached in memory and on disk (see ImagePipeline)
                RemoteImage(url: shown) {
                    Rectangle().fill(.fill.tertiary)
                } failure: {
                    MonogramArtwork(title: anime.title)
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityHidden(true)
        .task(id: anime.title) {
            if url == nil, seriesCovers { SeriesPosterStore.shared.request(anime) }
        }
    }
}

/// The monogram gradient at any size.
struct MonogramArtwork: View {
    let title: String

    var body: some View {
        let hash = title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let hue = Double(hash % 360) / 360
        LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.8),
                                Color(hue: (hue + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.5)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Text(title.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: 200, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.05)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(8)
            }
    }
}

/// A 2:3 poster with its title and one quiet line under it. Nothing on the art but a rank,
/// when there is one.
struct PosterCard: View {
    let anime: Anime
    /// What the card's called: the series' name for a season listed as its series.
    var title: String
    var caption: String?
    var rank: Int?
    /// Fixed width in horizontal rows; nil to fill a grid cell.
    var width: CGFloat?

    init(item: BrowseItem, width: CGFloat? = nil) {
        self.anime = item.anime
        self.title = item.seriesTitle ?? item.anime.title
        self.caption = item.caption
        self.rank = item.rank
        self.width = width
    }

    init(anime: Anime, title: String? = nil, caption: String?, width: CGFloat? = nil) {
        self.anime = anime
        self.title = title ?? anime.title
        self.caption = caption
        self.width = width
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(anime: anime, cornerRadius: 12)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text("\(rank)")
                            .font(.caption.weight(.heavy).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(.black.opacity(0.55), in: .circle)
                            .padding(6)
                    }
                }
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(caption ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("poster")
    }
}

/// The big banner: art, then title and one line of detail on a scrim deep enough to read on
/// any image.
struct SpotlightCard: View {
    let spotlight: SpotlightItem
    var showsSynopsis = false

    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true

    /// The series' TheTVDB background (database art), else the site's banner; neither while
    /// the background is being looked up (one picture, not the banner and then the background).
    private var art: URL? {
        guard seriesCovers else { return spotlight.banner }
        return SeriesPosterStore.shared.fanart(for: spotlight.item.anime) ?? (waiting ? nil : spotlight.banner)
    }

    private var waiting: Bool {
        seriesCovers && SeriesPosterStore.shared.fanart(for: spotlight.item.anime) == nil
            && SeriesPosterStore.shared.isWaiting(for: spotlight.item.anime)
    }

    var body: some View {
        Group {
            if waiting {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.fill.tertiary)
            } else {
                PosterImage(anime: spotlight.item.anime, url: art, cornerRadius: 20)
            }
        }
            .task(id: spotlight.item.anime.title) {
                if seriesCovers { SeriesPosterStore.shared.request(spotlight.item.anime) }
            }
            .overlay {
                // dark from about the middle down, then nearly opaque behind the text
                LinearGradient(stops: [.init(color: .clear, location: 0.3),
                                       .init(color: .black.opacity(0.55), location: 0.6),
                                       .init(color: .black.opacity(0.88), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .clipShape(.rect(cornerRadius: 20, style: .continuous))
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 5) {
                    // the series, not the season ("Black Clover", not "… Season 2")
                    Text(SeriesFolding.seriesTitle(spotlight.item.anime.title))
                        .font(.title2.bold())
                        .lineLimit(2)
                    Text([spotlight.item.caption, spotlight.aired].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .opacity(0.85)
                        .lineLimit(1)
                    if showsSynopsis, let synopsis = spotlight.synopsis {
                        Text(synopsis)
                            .font(.subheadline)
                            .opacity(0.85)
                            .lineLimit(2)
                            .padding(.top, 2)
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 6, y: 1)
                .padding(18)
                .frame(maxWidth: 560, alignment: .leading)
            }
            .contentShape(.rect(cornerRadius: 20))
            .hoverEffect()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("spotlight")
    }
}

/// A titled section whose title opens the full listing, when there is one.
struct SectionTitle: View {
    let title: String
    var destination: BrowseRoute?

    var body: some View {
        Group {
            if let destination {
                NavigationLink(value: destination) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "chevron.forward")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(PressedStyle())
            } else {
                Text(title)
            }
        }
        .font(.title3.bold())
        .padding(.horizontal, 20)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A list that didn't load (AniList's lists: no site to verify in a browser), and a retry; when
/// AniList has only asked to slow down, it's tried again by itself once it allows.
struct ListErrorView: View {
    let error: ProviderError
    var retry: () -> Void

    private var isBusy: Bool {
        if case .busy = error { return true }
        return false
    }

    var body: some View {
        ContentUnavailableView {
            Label(isBusy ? "One Moment" : "Couldn’t Load", systemImage: isBusy ? "hourglass" : "exclamationmark.triangle")
        } description: {
            Text(error.localizedDescription)
        } actions: {
            Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.glass)
        }
        .accessibilityIdentifier("error.state")
        .task {
            guard isBusy else { return }
            let wait = max(AniListGate.shared.blockedUntil.timeIntervalSinceNow, 1) + 1
            guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            retry()
        }
    }
}

/// Where a tab's navigation stack can go.
nonisolated enum BrowseRoute: Hashable, Sendable {
    /// A show: its page, or for one from an AniList list ("anilist:N"), found on the sources first.
    case anime(Anime)
    /// A show as AniList lists it (the schedule, a season chart): found on the sources, then its page.
    case listing(ShowInfo.Entry)
    case category(BrowseCategory)
    case genres
}

extension View {
    /// Every tab's stack opens shows, listings and the genre list the same way.
    func browseDestinations() -> some View {
        navigationDestination(for: BrowseRoute.self) { route in
            switch route {
            case .anime(let anime):
                // a show from an AniList list: found on the sources first
                if let entry = ShowInfo.Entry(listed: anime) {
                    ListingDestination(entry: entry)
                        .id(anime.id)
                } else {
                    AnimeDetailView(anime: anime)
                        .id(anime.id)
                }
            case .listing(let entry):
                ListingDestination(entry: entry)
                    .id(entry.id)
            case .category(let category):
                CategoryGridView(category: category)
                    .id(category.id)
            case .genres:
                GenreListView()
            }
        }
    }
}

/// Width-aware layouts: "wide" is the unfolded inner display (and anything that size).
nonisolated struct WideLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

nonisolated extension EnvironmentValues {
    var isWideLayout: Bool {
        get { self[WideLayoutKey.self] }
        set { self[WideLayoutKey.self] = newValue }
    }
}

extension View {
    /// Measures the view's width and tells everything inside whether it's wide.
    func measuresWideLayout(threshold: CGFloat = 560) -> some View {
        modifier(WideLayoutReader(threshold: threshold))
    }
}

private struct WideLayoutReader: ViewModifier {
    let threshold: CGFloat
    @State private var isWide = false

    func body(content: Content) -> some View {
        content
            .environment(\.isWideLayout, isWide)
            .onGeometryChange(for: Bool.self) { $0.size.width >= threshold } action: { isWide = $0 }
    }
}
