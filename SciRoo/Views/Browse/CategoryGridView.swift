import SwiftUI

/// One of AniList's lists (a ranking or a genre) as a poster grid that loads the next page as
/// you scroll, each series once, narrowed to TV or movies from the toolbar.
struct CategoryGridView: View {
    let category: BrowseCategory

    @Environment(HistoryStore.self) private var history
    @State private var kind: Discover.Kind = .all
    /// What `items` are (the filter they were loaded for).
    @State private var loadedKind: Discover.Kind?
    @State private var items: [BrowseItem] = []
    @State private var page = 0
    @State private var lastPage = 1
    @State private var phase: LoadPhase = .idle
    /// The filter a next page is on its way for.
    @State private var loadingMore: Discover.Kind?
    @State private var moreFailed = false
    @State private var geometry = FoldGeometry()
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screenShape) private var shape

    var body: some View {
        content
            .pageTitle(category.title)
            .toolbar {
                #if os(macOS)
                ToolbarSpacer(.flexible, placement: .primaryAction)
                #endif
                if !category.isMovies {
                    #if os(macOS)
                    ToolbarItem(placement: .primaryAction) {
                        Picker("Show", selection: $kind) { ForEach(Discover.Kind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                    }
                    #else
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Show", selection: $kind) {
                                ForEach(Discover.Kind.allCases) { Text($0.rawValue).tag($0) }
                            }
                        } label: {
                            Label("Filter", systemImage: kind == .all ? "line.3.horizontal.decrease.circle"
                                                                       : "line.3.horizontal.decrease.circle.fill")
                        }
                    }
                    #endif
                }
            }
            // again only for another filter (not each time the screen comes back into view)
            .task(id: kind) { if loadedKind != kind || items.isEmpty { await loadFirstPage() } }
    }

    /// "Top Rated", or "Top Rated (Movies)" when narrowed.
    private var listName: String {
        kind == .all ? category.title : "\(category.title) (\(kind.rawValue))"
    }

    #if os(macOS)
    @ViewBuilder
    private var content: some View {
        if items.isEmpty, case .failed(let error) = phase {
            ListErrorView(error: error) { Task { await loadFirstPage() } }
        } else {
            MacPosterPage(title: category.title, items: folded, isLoading: phase != .loaded, isLoadingMore: loadingMore != nil, hasFailed: moreFailed) {
                Task { await loadNextPage() }
            }
            .toolbar(removing: .title)
            .reloads { await loadFirstPage(fresh: true) }
        }
    }
    #else
    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            switch phase {
            case .failed(let error):
                ListErrorView(error: error) { Task { await loadFirstPage() } }
            case .loaded:
                ContentUnavailableView("Nothing Here Yet", systemImage: "square.grid.2x2",
                                       description: Text("AniList lists nothing under \(listName)."))
            case .idle, .loading:
                ScrollView {
                    heading
                    PosterPlaceholders(layout: FoldGridLayout.posters(for: geometry, text: textSize))
                        .padding(.vertical, 8)
                }
                .scrollDisabled(true)
                .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.read($0) } action: { geometry = $0 }
            }
        } else {
            let layout = FoldGridLayout.posters(for: geometry, text: textSize)
            let shown = folded
            ScrollView {
                heading
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 16) {
                    ForEach(shown) { item in
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            PosterCard(item: item)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                        .onAppear {
                            if item.id == shown.last?.id { Task { await loadNextPage() } }
                        }
                    }
                }
                .padding(.leading, layout.leadingInset)
                .padding(.trailing, layout.trailingInset)
                .padding(.vertical, 8)

                if page < lastPage {
                    Group {
                        if moreFailed {
                            Button("Load More", systemImage: "arrow.clockwise") { Task { await loadNextPage() } }
                                .buttonStyle(.glass)
                        } else {
                            ProgressView()
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
            .reloads { await loadFirstPage(fresh: true) }
            .onGeometryChange(for: FoldGeometry.self) { proxy in
                FoldGeometry.read(proxy)
            } action: { newValue in
                geometry = newValue
            }
        }
    }

    /// (in the bar along the top, where there is one)
    @ViewBuilder
    private var heading: some View {
        if shape.hasSideBar {
            PageHeading(title: category.title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, RowFit.margin)
                .padding(.top, 4)
        }
    }
    #endif

    /// Each series once (see SeriesFolding), opening the season you've been watching.
    private var folded: [BrowseItem] {
        let art = SeriesPosterStore.shared
        let watched = Dictionary(history.entries.map { (art.seriesKey(for: $0.anime), $0.anime) }, uniquingKeysWith: { first, _ in first })
        return SeriesFolding.fold(items, series: art.seriesKey(for:)) { key, anime in watched[key] ?? anime }
    }

    /// The first page: for another filter, in place of what's shown; pulled to refresh, over it.
    private func loadFirstPage(fresh: Bool = false) async {
        let asked = kind
        if !fresh, loadedKind != asked {
            items = []
            page = 0
            lastPage = 1
        }
        if items.isEmpty { phase = .loading }
        do {
            let first = try await Discover.page(category, kind: asked, page: 1, fresh: fresh)
            guard asked == kind else { return } // the filter changed meanwhile
            items = first.items
            page = first.page
            lastPage = first.lastPage
            loadedKind = asked
            moreFailed = false
            phase = .loaded
        } catch is CancellationError {
            // left the screen, or the filter changed
        } catch {
            if items.isEmpty { phase = .failed(ProviderError(error)) }
        }
    }

    /// The next page; and the one after, while a page only has more seasons of series already
    /// shown (the last poster stays the last, so scrolling wouldn't ask again).
    private func loadNextPage() async {
        guard loadingMore != kind, page < lastPage, !items.isEmpty else { return }
        let asked = kind
        loadingMore = asked
        defer { if loadingMore == asked { loadingMore = nil } }
        let last = folded.last?.id
        do {
            for _ in 0..<4 where page < lastPage {
                let next = try await Discover.page(category, kind: asked, page: page + 1)
                guard asked == kind, loadedKind == asked, next.page == page + 1 else { return } // or refreshed meanwhile
                let known = Set(items.map(\.id))
                items += next.items.filter { !known.contains($0.id) }
                page = next.page
                lastPage = max(next.lastPage, next.page)
                moreFailed = false
                if folded.last?.id != last { return }
            }
            // still nothing new: the button carries on from here
            moreFailed = page < lastPage
        } catch is CancellationError {
            // left the screen
        } catch {
            moreFailed = true
        }
    }
}

#if os(iOS)
/// Every genre.
struct GenreListView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.screenShape) private var shape

    var body: some View {
        Group {
            if shape.isSpread {
                let half = store.genres.count / 2
                Spread {
                    TilePage(title: "Genres", categories: Array(store.genres.prefix(half)), across: 3, trailing: 0)
                } trailing: {
                    TilePage(title: " ", categories: Array(store.genres.dropFirst(half)), across: 3, leading: 0)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if shape.hasSideBar { PageHeading(title: "Genres").padding(.horizontal, RowFit.margin) }
                        CategoryTiles(categories: store.genres, height: 84, across: shape.isWide ? 4 : 2)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .pageTitle("Genres")
    }
}
#endif
