#if os(macOS)
import SwiftUI

/// Where the sidebar goes.
nonisolated enum MacPlace: Hashable, Sendable, RawRepresentable {
    case home, schedule, search, history, downloads
    /// One of AniList's lists, or a genre, by its path (see `BrowseCategory`).
    case list(String)

    init?(rawValue: String) {
        switch rawValue {
        case "home": self = .home
        case "schedule": self = .schedule
        case "search": self = .search
        case "history": self = .history
        case "downloads": self = .downloads
        default:
            guard rawValue.hasPrefix("list:") else { return nil }
            self = .list(String(rawValue.dropFirst(5)))
        }
    }

    var rawValue: String {
        switch self {
        case .home: "home"
        case .schedule: "schedule"
        case .search: "search"
        case .history: "history"
        case .downloads: "downloads"
        case .list(let path): "list:" + path
        }
    }
}

/// What was last asked for in the search field (asked again, it's another ask).
nonisolated struct SearchAsk: Equatable, Sendable {
    var text = ""
    var turn = 0
}

/// The Mac's window: everywhere there is to go down the side, the page beside it, and the search
/// field at hand on all of them.
struct MacRootView: View {
    @SceneStorage("place") private var stored = MacPlace.home.rawValue
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var ask = SearchAsk()
    /// Where search was opened from: back to it once the field's cleared.
    @State private var before: MacPlace = .home
    @FocusState private var isSearching: Bool
    @AppStorage(Prefs.recentSearches) private var recents = ""

    private var place: MacPlace { MacPlace(rawValue: stored) ?? .home }

    var body: some View {
        NavigationSplitView {
            MacSidebar(place: Binding(get: { place }, set: { go(to: $0) }))
                .navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 280)
        } detail: {
            NavigationStack(path: $path) {
                page.browseDestinations()
            }
            .id(place) // (each place its own pages, from the top)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search anime")
        .searchFocused($isSearching)
        .searchSuggestions {
            if query.isEmpty {
                ForEach(recents.split(separator: "\n").map(String.init), id: \.self) { recent in
                    Label(recent, systemImage: "clock.arrow.circlepath").searchCompletion(recent)
                }
            }
        }
        .onSubmit(of: .search) { search() }
        .onChange(of: query) { _, text in
            if text.isEmpty, place == .search { stored = before.rawValue }
        }
        .focusedSceneValue(\.place, Binding(get: { place }, set: { go(to: $0) }))
        .focusedSceneValue(\.findAction, MenuAction { isSearching = true })
        .frame(minWidth: 860, minHeight: 560)
        .hostsPlayer()
        .onAppear { LaunchClock.markFirstScreen() }
    }

    @ViewBuilder
    private var page: some View {
        switch place {
        case .home: MacHomePage()
        case .schedule: MacSchedulePage()
        case .search: SearchView(ask: ask)
        case .history: MacHistoryPage()
        case .downloads: MacDownloadsPage()
        case .list(let path): CategoryGridView(category: BrowseCategory.known(path)).id(path)
        }
    }

    private func go(to new: MacPlace) {
        path = NavigationPath()
        if new != .search, place == .search { query = "" }
        stored = new.rawValue
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if place != .search { before = place }
        ask = SearchAsk(text: text, turn: ask.turn + 1)
        path = NavigationPath()
        stored = MacPlace.search.rawValue
    }
}

extension BrowseCategory {
    /// The list at a path, with its name and symbol.
    static func known(_ path: String) -> BrowseCategory {
        (discover + genres).first { $0.path == path } ?? BrowseCategory(title: String(path.split(separator: "/").last ?? "List"), path: path)
    }
}

private struct MacSidebar: View {
    @Binding var place: MacPlace
    @Environment(DownloadStore.self) private var downloads
    @AppStorage("sidebar.genres") private var showsGenres = true

    var body: some View {
        let waiting = downloads.items.values.count { $0.state == .downloading || $0.state == .queued }
        List(selection: Binding<MacPlace?>(get: { place }, set: { new in if let new { place = new } })) {
            Label("Home", systemImage: "house").tag(MacPlace.home)
            Label("Schedule", systemImage: "calendar").tag(MacPlace.schedule)
            Section("Discover") {
                ForEach(BrowseCategory.discover) { list in Label(list.title, systemImage: list.symbol).tag(MacPlace.list(list.path)) }
            }
            Section("Library") {
                Label("History", systemImage: "clock").tag(MacPlace.history)
                Label("Downloads", systemImage: "arrow.down.circle").badge(waiting).tag(MacPlace.downloads)
            }
            Section("Genres", isExpanded: $showsGenres) {
                ForEach(BrowseCategory.genres) { genre in Label(genre.title, systemImage: genre.macSymbol).tag(MacPlace.list(genre.path)) }
            }
        }
        .listStyle(.sidebar)
    }
}

private extension BrowseCategory {
    /// A genre's own symbol, to find it by down the sidebar.
    var macSymbol: String {
        switch title {
        case "Action": "bolt"
        case "Romance": "heart"
        case "Comedy": "face.smiling"
        case "Fantasy": "wand.and.stars"
        case "Adventure": "map"
        case "Drama": "theatermasks"
        case "Slice of Life": "cup.and.saucer"
        case "Sci-Fi": "atom"
        case "Mystery": "magnifyingglass"
        case "Supernatural": "moon.stars"
        case "Psychological": "brain.head.profile"
        case "Thriller": "eye"
        case "Horror": "flashlight.on.fill"
        case "Sports": "figure.run"
        case "Mecha": "gearshape.2"
        case "Music": "music.note"
        case "Mahou Shoujo": "sparkles"
        case "Isekai": "door.left.hand.open"
        case "Shounen": "flame"
        case "Seinen": "book.closed"
        case "School": "graduationcap"
        case "Martial Arts": "figure.martial.arts"
        case "Iyashikei": "leaf"
        default: symbol
        }
    }
}
#endif
