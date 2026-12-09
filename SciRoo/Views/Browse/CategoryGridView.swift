import SwiftUI

/// One listing (a category or a genre) as a poster grid that loads the next page as you scroll.
struct CategoryGridView: View {
    let category: BrowseCategory

    @Environment(HistoryStore.self) private var history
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
            .task { if items.isEmpty { await loadFirstPage() } }
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            switch phase {
            case .failed(let error):
                ErrorStateView(error: error, source: .hianime) { Task { await loadFirstPage() } }
            case .loaded:
                ContentUnavailableView("Nothing Here Yet", systemImage: "square.grid.2x2",
                                       description: Text("HiAnime doesn’t list anything under \(category.title)."))
            case .idle, .loading:
                ProgressView("Loading \(category.title)…")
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

    private func loadFirstPage(fresh: Bool = false) async {
        if items.isEmpty { phase = .loading }
        do {
            let first = try await HiAnime.shared.category(category, page: 1, fresh: fresh)
            items = first.items
            page = first.page
            lastPage = first.lastPage
            moreFailed = false
            phase = .loaded
        } catch is CancellationError {
            // left the screen
        } catch {
            if items.isEmpty { phase = .failed(ProviderError(error)) }
        }
    }

    private func loadNextPage() async {
        guard !loadingMore, page < lastPage, !items.isEmpty else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await HiAnime.shared.category(category, page: page + 1)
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

/// Every genre the site lists.
struct GenreListView: View {
    @Environment(BrowseStore.self) private var store

    var body: some View {
        ScrollView {
            GenreChips(genres: store.genres)
                .padding(20)
        }
        .navigationTitle("Genres")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadHome() }
    }
}
