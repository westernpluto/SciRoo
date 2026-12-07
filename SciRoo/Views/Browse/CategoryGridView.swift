import SwiftUI

/// One listing (a category or a genre) as a poster grid that loads the next page as you scroll.
struct CategoryGridView: View {
    let category: BrowseCategory
    let open: OpenAnime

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
            let layout = FoldGridLayout.make(for: geometry, minCellWidth: 104, spacing: 12, maxColumns: 8)
            ScrollView {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 18) {
                    ForEach(items) { item in
                        Button { open(item.anime) } label: {
                            PosterCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                        .onAppear {
                            if item.id == items.last?.id { Task { await loadNextPage() } }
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
            .refreshable { await loadFirstPage() }
            .onGeometryChange(for: FoldGeometry.self) { proxy in
                FoldGeometry.read(proxy)
            } action: { newValue in
                geometry = newValue
            }
        }
    }

    private func loadFirstPage() async {
        if items.isEmpty { phase = .loading }
        do {
            let first = try await HiAnime.shared.category(category, page: 1)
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

/// Every genre the site lists, as a grid of tiles.
struct GenreListView: View {
    let openCategory: @MainActor (BrowseCategory) -> Void
    @Environment(BrowseStore.self) private var store

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(store.genres) { genre in
                    Button { openCategory(genre) } label: {
                        GenreTile(genre: genre)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .navigationTitle("Genres")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadHome() }
    }
}

/// A genre as a colored tile (stable color per name).
struct GenreTile: View {
    let genre: BrowseCategory

    var body: some View {
        let hash = genre.title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let hue = Double(hash % 360) / 360
        Text(genre.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .padding(.horizontal, 14)
            .background(
                LinearGradient(colors: [Color(hue: hue, saturation: 0.6, brightness: 0.75),
                                        Color(hue: hue, saturation: 0.75, brightness: 0.5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14))
            .hoverEffect()
    }
}
