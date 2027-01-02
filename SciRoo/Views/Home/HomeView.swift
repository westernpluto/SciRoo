#if os(iOS)
import SwiftUI

/// The home page: the spotlight, what you were watching, then a few lists from AniList (what's
/// trending, this season, the Top 10 airing, what's coming) and the genres, each list a
/// different shape so the page reads at a glance. However the phone's folded or turned, the
/// spotlight and the first row fill the screen exactly, and rows hold whole cards.
struct HomeView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(HistoryStore.self) private var history
    @Environment(\.screenShape) private var shape
    @State private var page = Page()

    /// The page as it lies between the system's edges, and how much those keep above and below.
    nonisolated private struct Page: Equatable, Sendable {
        var size = CGSize(width: 382, height: 620)
        var top: CGFloat = 24
        var bottom: CGFloat = 34

        init() {}
        init(_ proxy: GeometryProxy) {
            size = proxy.settledSize
            top = proxy.settledSafeArea.top
            bottom = proxy.settledSafeArea.bottom
        }
    }

    private static let gap: CGFloat = 28
    private var posterWidth: CGFloat { RowFit.width(in: page.size.width, ideal: shape.isWide ? 126 : 104, least: 3) }
    private var resumeWidth: CGFloat { RowFit.width(in: page.size.width, ideal: shape.isWide ? 270 : 166) }

    /// All of the screen the first row under it doesn't need (from the very top, behind the clock).
    private var heroHeight: CGFloat {
        let screen = page.size.height + page.top + page.bottom
        let row = history.recent.isEmpty ? posterWidth * 1.5 + 40 : resumeWidth * 9 / 16 + 44
        // (the row after that one starts just out of sight: nothing's cut off at the foot)
        return min(max(screen - max(page.bottom - 10, 24) - Self.gap - 36 - row, screen * 0.44), screen * 0.67).rounded()
    }

    /// The hero's own height of the way down: the bar says where you are again.
    @State private var isPastHero = false
    private var hasHero: Bool { store.home?.spotlight.isEmpty == false }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.gap) {
                if let home = store.home, !home.spotlight.isEmpty {
                    HomeHero(items: spotlight(home.spotlight), height: heroHeight, top: page.top)
                }
                if !history.recent.isEmpty {
                    continueWatching
                }
                feed
            }
            .padding(.top, hasHero ? 0 : 8)
            .padding(.bottom, 24)
        }
        .scrollEdgeEffectHidden(!isPastHero, for: .top)
        .onScrollGeometryChange(for: Bool.self) { [height = heroHeight] in $0.contentOffset.y + $0.contentInsets.top > height * 0.7 } action: { isPastHero = $1 }
        .onGeometryChange(for: Page.self) { Page($0) } action: { page = $0 }
        .accessibilityIdentifier("home.feed")
        .accessibilityValue(LaunchClock.status(feedShown: store.home != nil, reporting: UITesting.isActive))
        .pageTitle("Home")
        .toolbar {
            // not over the art
            if !shape.hasSideBar {
                ToolbarItem(placement: .principal) {
                    Text("Home").font(.headline)
                        .opacity(isPastHero || !hasHero ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: isPastHero)
                }
            }
        }
        .task { await store.loadHome() }
        .refreshable { await store.loadHome(force: true) }
    }

    @ViewBuilder
    private var feed: some View {
        if let home = store.home {
            ForEach(home.sections) { section in
                if section.isRanked {
                    topTen(section)
                } else {
                    row(section)
                }
            }
            genres
        } else {
            switch store.phase {
            case .failed(let error):
                ListErrorView(error: error) { Task { await store.loadHome(force: true) } }
                    .frame(minHeight: 360)
            default:
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 360)
            }
        }
    }

    // MARK: Rows

    /// The list with each series once (see `SeriesFolding`), opening the season you've been
    /// watching of it, if any.
    private func folded(_ items: [BrowseItem]) -> [BrowseItem] {
        let art = SeriesPosterStore.shared
        var watched: [String: Anime] = [:]
        for entry in history.entries where watched[art.seriesKey(for: entry.anime)] == nil {
            watched[art.seriesKey(for: entry.anime)] = entry.anime
        }
        return SeriesFolding.fold(items, series: art.seriesKey(for:)) { key, anime in watched[key] ?? anime }
    }

    /// A series once here too (its new season and the one before can both be trending).
    private func spotlight(_ items: [SpotlightItem]) -> [SpotlightItem] {
        var seen = Set<String>()
        return items.filter { seen.insert(SeriesPosterStore.shared.seriesKey(for: $0.item.anime)).inserted }
    }

    /// Ranks counted again after folding (1, 2, 3, not 1, 2, 4).
    private func ranked(_ items: [BrowseItem]) -> [BrowseItem] {
        items.enumerated().map { index, item in
            var item = item
            if item.rank != nil { item.rank = index + 1 }
            return item
        }
    }

    /// Continue Watching: a series once, at the season watched last.
    private var continuing: [HistoryEntry] {
        let art = SeriesPosterStore.shared
        var seen = Set<String>()
        return history.recent.filter { seen.insert(art.seriesKey(for: $0.anime)).inserted }
    }

    /// Posters and their titles: nothing else under them, so a row reads as its art.
    private func row(_ section: HomeFeed.Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: section.title, destination: section.category.map(BrowseRoute.category))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: RowFit.gap) {
                    ForEach(folded(section.items)) { item in
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            PosterCard(anime: item.anime, title: item.seriesTitle ?? item.anime.title, caption: nil, width: posterWidth)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Continue Watching")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: RowFit.gap) {
                    ForEach(continuing.prefix(12)) { entry in
                        NavigationLink(value: BrowseRoute.anime(entry.anime)) {
                            ResumeCard(entry: entry, width: resumeWidth)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu {
                            OpenInNewWindowButton(anime: entry.anime)
                            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                history.remove(entry.anime)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Top 10

    /// The Top 10 as one row: each poster behind its big number, no titles.
    private func topTen(_ section: HomeFeed.Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: section.title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(ranked(folded(section.items))) { item in
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            RankedCard(rank: item.rank ?? 0, item: item, width: posterWidth)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollClipDisabled() // (the posters' shadows)
        }
    }

    // MARK: Genres

    /// One line of genres to scroll; the title opens them all.
    private var genres: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Genres", destination: .genres)
            ScrollView(.horizontal) {
                LazyHStack(spacing: RowFit.gap) {
                    ForEach(store.genres) { genre in
                        NavigationLink(value: BrowseRoute.category(genre)) {
                            CategoryTile(category: genre, art: store.art[genre.path], height: 76).frame(width: RowFit.width(in: page.size.width, ideal: 158))
                        }
                        .buttonStyle(PressedStyle())
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
        .task { await store.loadArt() }
    }
}

/// A Top 10 poster with its number big beside it, the poster over the number's edge.
private struct RankedCard: View {
    let rank: Int
    let item: BrowseItem
    let width: CGFloat

    private var title: String { item.seriesTitle ?? item.anime.title }

    var body: some View {
        HStack(alignment: .bottom, spacing: -width * 0.12) {
            Text("\(rank)")
                .font(.system(size: width * 0.95, weight: .black, design: .rounded).monospacedDigit())
                .kerning(-width * 0.05)
                .foregroundStyle(LinearGradient(colors: [.primary.opacity(0.75), .primary.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                .lineLimit(1)
                .fixedSize()
                .offset(y: width * 0.14)
            PosterImage(anime: item.anime, cornerRadius: 12)
                .frame(width: width, height: width * 1.5)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("Number \(rank)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("poster")
    }
}
#endif
