import SwiftUI

/// Continue Watching from your history, then hianime's home page: spotlight, trending,
/// top airing / popular / favorite / completed, latest episodes, new and upcoming, the Top 10
/// and genres. Rows scroll sideways, so on iPhone Duo's inner display the feed fits the leading
/// half and the chosen show opens in the other.
struct HomeView: View {
    let navigator: BrowseNavigator
    private var open: OpenAnime { { anime in navigator.open(anime) } }

    @Environment(BrowseStore.self) private var store
    @Environment(HistoryStore.self) private var history
    @State private var period: HomeFeed.Period = .day
    @State private var width: CGFloat = 390

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if !history.recent.isEmpty {
                    continueWatching
                }
                feed
            }
            .padding(.vertical, 12)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("Home")
        .task { await store.loadHome() }
        .refreshable { await store.loadHome(force: true) }
    }

    @ViewBuilder
    private var feed: some View {
        if let home = store.home {
            if !home.spotlight.isEmpty {
                SpotlightCarousel(items: home.spotlight, cardWidth: max(width - 32, 200), open: open)
            }
            if !home.trending.isEmpty {
                PosterRow(title: "Trending", items: home.trending, category: nil, open: open,
                          seeAll: { navigator.open($0) })
            }
            ForEach(home.sections) { section in
                PosterRow(title: section.title, items: section.items, category: section.category, open: open,
                          seeAll: { navigator.open($0) })
            }
            if !home.top10.isEmpty {
                topTen(home.top10)
            }
            if !home.genres.isEmpty {
                genres(home.genres)
            }
        } else {
            switch store.phase {
            case .failed(let error):
                ErrorStateView(error: error, source: .hianime) {
                    Task { await store.loadHome(force: true) }
                }
                .frame(minHeight: 360)
            default:
                ProgressView("Loading what’s on…")
                    .frame(maxWidth: .infinity, minHeight: 360)
            }
        }
    }

    // MARK: Continue Watching

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Continue Watching")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(history.recent.prefix(12)) { entry in
                        Button { open(entry.anime) } label: {
                            ContinueCard(entry: entry,
                                         progress: history.progress(for: entry.anime,
                                                                    episode: Episode(id: "", number: entry.lastEpisode)))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            OpenInNewWindowButton(anime: entry.anime)
                            Button("Remove from History", systemImage: "trash", role: .destructive) {
                                history.remove(entry.anime)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Top 10

    private func topTen(_ lists: [HomeFeed.Period: [BrowseItem]]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Top 10")
            Picker("Period", selection: $period) {
                ForEach(HomeFeed.Period.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            let items = lists[period] ?? []
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { open(item.anime) } label: {
                        TopTenRow(rank: item.rank ?? (items.firstIndex(of: item) ?? 0) + 1, item: item)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                    if item.id != items.last?.id {
                        Divider().padding(.leading, 112)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: Genres

    private func genres(_ genres: [BrowseCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Genres")
                Spacer()
                Button("See All") { navigator.show(.genres) }
                    .padding(.trailing, 16)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(genres.prefix(12)) { genre in
                    Button { navigator.open(genre) } label: {
                        GenreTile(genre: genre)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Pieces

private struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A titled row of posters, with "See All" when the site has a listing for it.
struct PosterRow: View {
    let title: String
    let items: [BrowseItem]
    let category: BrowseCategory?
    let open: OpenAnime
    let seeAll: @MainActor (BrowseCategory) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: title)
                Spacer()
                if let category {
                    Button("See All") { seeAll(category) }
                        .padding(.trailing, 16)
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        Button { open(item.anime) } label: {
                            PosterCard(item: item, width: 116)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

/// The banner carousel: one show per page, snapping.
private struct SpotlightCarousel: View {
    let items: [SpotlightItem]
    let cardWidth: CGFloat
    let open: OpenAnime

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(items) { spotlight in
                    Button { open(spotlight.item.anime) } label: {
                        SpotlightCard(spotlight: spotlight)
                            .frame(width: cardWidth)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { OpenInNewWindowButton(anime: spotlight.item.anime) }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }
}

private struct SpotlightCard: View {
    let spotlight: SpotlightItem

    var body: some View {
        PosterImage(anime: spotlight.item.anime, url: spotlight.banner, cornerRadius: 18)
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if let rank = spotlight.item.rank {
                        Text("#\(rank) Spotlight")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tint)
                    }
                    Text(spotlight.item.anime.title)
                        .font(.title3.bold())
                        .lineLimit(2)
                    Text([spotlight.item.summary, spotlight.aired].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                    if let synopsis = spotlight.synopsis {
                        Text(synopsis)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(2)
                    }
                }
                .foregroundStyle(.white)
                .padding(16)
            }
            .contentShape(.rect(cornerRadius: 18))
            .hoverEffect()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
    }
}

private struct ContinueCard: View {
    let entry: HistoryEntry
    let progress: EpisodeProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(anime: entry.anime)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let progress, progress.fraction > 0.02, !progress.isFinished {
                        ProgressView(value: progress.fraction)
                            .progressViewStyle(.linear)
                            .padding(8)
                    }
                }
            Text(entry.anime.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
            Text("Episode \(entry.lastEpisode) · \(entry.mode.label)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 116)
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct TopTenRow: View {
    let rank: Int
    let item: BrowseItem

    var body: some View {
        HStack(spacing: 12) {
            Text(String(format: "%02d", rank))
                .font(.title2.weight(.heavy).monospacedDigit())
                .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 40, alignment: .leading)
            PosterImage(anime: item.anime, cornerRadius: 8)
                .frame(width: 48, height: 68)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.anime.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
