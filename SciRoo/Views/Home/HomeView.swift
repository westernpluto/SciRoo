import SwiftUI

/// The home page: the spotlight, what you were watching, then hianime's rows, the Top 10 and
/// genres. One column that uses the width it gets: folded, a phone-sized feed; unfolded, a
/// wider spotlight with its synopsis, bigger posters and a two-column Top 10.
struct HomeView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(HistoryStore.self) private var history
    @Environment(\.isWideLayout) private var isWide
    @State private var period: HomeFeed.Period = .day
    @State private var viewport = CGSize.zero

    private var posterWidth: CGFloat { isWide ? 150 : 118 }

    /// 4:3 folded, 2:1 unfolded, but never more than 55% of the screen's height, so unfolded
    /// in landscape the rows still show below it.
    private var spotlightHeight: CGFloat {
        let width = max(viewport.width - 40, 200)
        let natural = width * (isWide ? 0.5 : 0.75)
        return viewport.height > 0 ? min(natural, viewport.height * 0.55) : natural
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if let home = store.home, !home.spotlight.isEmpty {
                    spotlight(home.spotlight)
                }
                if !history.recent.isEmpty {
                    continueWatching
                }
                feed
            }
            .padding(.vertical, 8)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
        .accessibilityIdentifier("home.feed")
        .accessibilityValue(LaunchClock.status(feedShown: store.home != nil, reporting: UITesting.isActive))
        .navigationTitle("Home")
        .task { await store.loadHome() }
        .refreshable { await store.loadHome(force: true) }
    }

    @ViewBuilder
    private var feed: some View {
        if let home = store.home {
            if !home.trending.isEmpty {
                row("Trending", items: ranked(folded(home.trending)), destination: nil)
            }
            ForEach(home.sections) { section in
                row(section.title, items: folded(section.items), destination: section.category.map(BrowseRoute.category))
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
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 360)
            }
        }
    }

    // MARK: Spotlight

    private func spotlight(_ items: [SpotlightItem]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(items) { spotlight in
                    NavigationLink(value: BrowseRoute.anime(spotlight.item.anime)) {
                        SpotlightCard(spotlight: spotlight, showsSynopsis: isWide)
                            .containerRelativeFrame(.horizontal)
                            .frame(height: spotlightHeight)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { OpenInNewWindowButton(anime: spotlight.item.anime) }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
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

    private func row(_ title: String, items: [BrowseItem], destination: BrowseRoute?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: title, destination: destination)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            PosterCard(item: item, width: posterWidth)
                        }
                        .buttonStyle(.plain)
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
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(continuing.prefix(12)) { entry in
                        NavigationLink(value: BrowseRoute.anime(entry.anime)) {
                            ContinueCard(entry: entry, progress: history.progress(for: entry.anime,
                                                                                  episode: Episode(id: "", number: entry.lastEpisode)))
                                .frame(width: posterWidth)
                        }
                        .buttonStyle(.plain)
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

    private func topTen(_ lists: [HomeFeed.Period: [BrowseItem]]) -> some View {
        let items = ranked(folded(lists[period] ?? []))
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle(title: "Top 10")
                Spacer()
                Picker("Period", selection: $period) {
                    ForEach(HomeFeed.Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .padding(.trailing, 20)
            }
            // unfolded: two columns, so ten rows don't run the length of a tall screen
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: isWide ? 2 : 1),
                      alignment: .leading, spacing: 4) {
                ForEach(items) { item in
                    NavigationLink(value: BrowseRoute.anime(item.anime)) {
                        TopTenRow(rank: item.rank ?? (items.firstIndex(of: item) ?? 0) + 1, item: item)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: Genres

    private func genres(_ genres: [BrowseCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Genres", destination: .genres)
            GenreChips(genres: Array(genres.prefix(isWide ? 18 : 10)))
                .padding(.horizontal, 20)
        }
    }
}

/// A poster with your progress on it, the title, and where you are.
struct ContinueCard: View {
    let entry: HistoryEntry
    let progress: EpisodeProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(anime: entry.anime, cornerRadius: 12)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let progress, progress.fraction > 0.02, !progress.isFinished {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.35))
                                Capsule().fill(.white).frame(width: proxy.size.width * progress.fraction)
                            }
                        }
                        .frame(height: 4)
                        .padding(10)
                    }
                }
            Text(entry.anime.title)
                .font(.footnote.weight(.medium))
                .lineLimit(2, reservesSpace: true)
            Text("Episode \(entry.lastEpisode)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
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
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(.title.weight(.heavy).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 36, alignment: .center)
            PosterImage(anime: item.anime, cornerRadius: 8)
                .frame(width: 46, height: 66)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.seriesTitle ?? item.anime.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(item.caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Genres as quiet capsules that wrap to the width.
struct GenreChips: View {
    let genres: [BrowseCategory]

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(genres) { genre in
                NavigationLink(value: BrowseRoute.category(genre)) {
                    Text(genre.title)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.fill.tertiary, in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lays children out left to right, wrapping to new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
