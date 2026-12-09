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
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var geometry = FoldGeometry()

    var body: some View {
        content
            .navigationTitle(category.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !category.isMovies {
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
                }
            }
            // again only for another filter (not each time the screen comes back into view)
            .task(id: kind) { if loadedKind != kind || items.isEmpty { await loadFirstPage() } }
    }

    /// "Top Rated", or "Top Rated (Movies)" when narrowed.
    private var listName: String {
        kind == .all ? category.title : "\(category.title) (\(kind.rawValue))"
    }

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
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            let layout = FoldGridLayout.make(for: geometry, minCellWidth: 112, spacing: 14, margin: 20, maxColumns: 8)
            // each series once (see SeriesFolding), opening the season you've been watching
            let art = SeriesPosterStore.shared
            let watched = Dictionary(history.entries.map { (art.seriesKey(for: $0.anime), $0.anime) }, uniquingKeysWith: { first, _ in first })
            let shown = SeriesFolding.fold(items, series: art.seriesKey(for:)) { key, anime in watched[key] ?? anime }
            ScrollView {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 20) {
                    ForEach(shown) { item in
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            PosterCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                        .onAppear {
                            if item.id == shown.last?.id { Task { await loadNextPage() } }
                        }
                    }
                }
                .padding(.leading, layout.leadingInset)
                .padding(.trailing, layout.trailingInset)
                .padding(.vertical, 12)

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
            .refreshable { await loadFirstPage(fresh: true) }
            .onGeometryChange(for: FoldGeometry.self) { proxy in
                FoldGeometry.read(proxy)
            } action: { newValue in
                geometry = newValue
            }
        }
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

    private func loadNextPage() async {
        guard !loadingMore, page < lastPage, !items.isEmpty else { return }
        let asked = kind
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await Discover.page(category, kind: asked, page: page + 1)
            guard asked == kind else { return }
            let known = Set(items.map(\.id))
            items += next.items.filter { !known.contains($0.id) }
            page = next.page
            lastPage = max(next.lastPage, next.page)
            moreFailed = false
        } catch is CancellationError {
            // left the screen
        } catch {
            moreFailed = true
        }
    }
}

/// Every genre.
struct GenreListView: View {
    @Environment(BrowseStore.self) private var store

    var body: some View {
        ScrollView {
            GenreChips(genres: store.genres)
                .padding(20)
        }
        .navigationTitle("Genres")
        .navigationBarTitleDisplayMode(.inline)
    }
}
